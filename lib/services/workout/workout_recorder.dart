import 'dart:async';

import 'package:flutter/foundation.dart';

import '../sensors/sensor_quantity.dart';
import 'power_speed_model.dart';
import 'ride_screenshot.dart';
import 'trainer_metrics.dart';
import 'workout_sample.dart';
import 'workout_summary.dart';

enum WorkoutState { idle, recording, paused }

/// One paused stretch of a ride. Exported to Apple Health as a pause/resume
/// event pair so the workout's duration reflects active time only.
class WorkoutPause {
  final DateTime start;
  final DateTime end;
  const WorkoutPause({required this.start, required this.end});
}

class WorkoutResult {
  final List<WorkoutSample> samples;
  final DateTime startedAt;
  final DateTime endedAt;
  final Duration activeDuration;
  final List<WorkoutPause> pauses;
  final WorkoutSummary summary;

  /// Shifts during the ride; null when the source has no gears.
  final int? gearChanges;

  /// Screenshots BikeControl captured during the ride, oldest first.
  final List<RideScreenshot> screenshots;

  /// The second sensors recorded for comparison, and the main sensors they
  /// were compared with when not the trainer, by quantity.
  final Map<SensorQuantity, String> compareNames;
  final Map<SensorQuantity, String> compareMainNames;
  WorkoutResult({
    required this.samples,
    required this.startedAt,
    required this.endedAt,
    required this.activeDuration,
    required this.pauses,
    required this.summary,
    this.gearChanges,
    this.screenshots = const [],
    this.compareNames = const {},
    this.compareMainNames = const {},
  });
}

/// What a ride in progress has added up to so far, for the live tiles.
/// Worked out the way the saved summary is: the mean of every sample.
class LiveRideStats {
  const LiveRideStats({required this.avgPowerW, required this.speedKph, required this.distanceKm});

  /// Null until a sample has power.
  final int? avgPowerW;

  /// The latest sample's speed.
  final double? speedKph;

  /// Null while nothing has reported speed.
  final double? distanceKm;
}

class WorkoutRecorder {
  /// The clock the ride is timed by. Settable so tests on a fake clock can
  /// point the app's own recorder there.
  DateTime Function() nowProvider;
  final Duration tick;

  final ValueNotifier<WorkoutState> state = ValueNotifier(WorkoutState.idle);
  final ValueNotifier<Duration> elapsed = ValueNotifier(Duration.zero);

  /// The ride so far, updated every tick; null while idle.
  final ValueNotifier<LiveRideStats?> live = ValueNotifier(null);
  int _powerSum = 0;
  int _powerCount = 0;
  double _speedSum = 0;
  int _speedCount = 0;
  final List<WorkoutSample> samples = [];

  /// Shifts (rear and front) since the ride started.
  final ValueNotifier<int> gearChanges = ValueNotifier(0);
  bool _hasGearSource = false;
  ValueListenable<int>? _gear;
  ValueListenable<Object?>? _frontRing;

  final List<RideScreenshot> _screenshots = [];

  /// The second sensors' names, from the last second each reported: they
  /// stay with the ride after a sensor drops.
  final Map<SensorQuantity, String> _compareNames = {};
  final Map<SensorQuantity, String> _compareMainNames = {};

  DateTime? _startedAt;
  DateTime? _lastResumedAt;
  DateTime? _pausedAt;
  final List<WorkoutPause> _pauses = [];
  Duration _accumulatedActive = Duration.zero;
  Timer? _timer;
  TrainerMetrics? _metrics;
  final PowerSpeedModel _speedModel = PowerSpeedModel();
  DateTime? _lastSampleAt;

  WorkoutRecorder({DateTime Function()? nowProvider, this.tick = const Duration(seconds: 1)})
    : nowProvider = nowProvider ?? DateTime.now;

  DateTime? get startedAt => _startedAt;

  void start(TrainerMetrics metrics) {
    if (state.value != WorkoutState.idle) return;
    _metrics = metrics;
    _startedAt = nowProvider();
    _lastResumedAt = _startedAt;
    _accumulatedActive = Duration.zero;
    samples.clear();
    _pauses.clear();
    _screenshots.clear();
    _compareNames.clear();
    _compareMainNames.clear();
    gearChanges.value = 0;
    _hasGearSource = false;
    _bindGears(metrics);
    _speedModel.reset();
    _lastSampleAt = null;
    state.value = WorkoutState.recording;
    _timer = Timer.periodic(tick, (_) => _onTick());
  }

  /// Follows [metrics]' gears. Rebinding (a reconnect rebuilt the
  /// definition) only listens from here on: the fresh notifier's starting
  /// gear is not a shift.
  void _bindGears(TrainerMetrics metrics) {
    _unbindGears();
    _gear = metrics.gear?..addListener(_onShift);
    _frontRing = metrics.frontRing?..addListener(_onShift);
    if (_gear != null || _frontRing != null) _hasGearSource = true;
  }

  void _unbindGears() {
    _gear?.removeListener(_onShift);
    _frontRing?.removeListener(_onShift);
    _gear = null;
    _frontRing = null;
  }

  void _onShift() {
    if (state.value == WorkoutState.idle) return;
    gearChanges.value++;
  }

  /// Keeps a screenshot BikeControl just saved with the running ride (also
  /// while paused). False, and nothing kept, when no ride is recording.
  bool addScreenshot(String path, {DateTime? at}) {
    if (state.value == WorkoutState.idle) return false;
    _screenshots.add(RideScreenshot(path: path, takenAt: at ?? nowProvider()));
    return true;
  }

  /// Points sampling at a new source without touching timing — the trainer
  /// reconnected and its definition (and notifiers) were rebuilt.
  void updateMetrics(TrainerMetrics metrics) {
    if (state.value == WorkoutState.idle) return;
    if (!identical(metrics.gear, _gear) || !identical(metrics.frontRing, _frontRing)) _bindGears(metrics);
    _metrics = metrics;
  }

  /// [at] backdates the pause (never before the last resume): automatic
  /// pausing only notices a standstill some seconds after it began.
  void pause({DateTime? at}) {
    if (state.value != WorkoutState.recording) return;
    final resumedAt = _lastResumedAt!;
    var pausedAt = at ?? nowProvider();
    if (pausedAt.isBefore(resumedAt)) pausedAt = resumedAt;
    _accumulatedActive += pausedAt.difference(resumedAt);
    _lastResumedAt = null;
    _pausedAt = pausedAt;
    state.value = WorkoutState.paused;
  }

  void resume() {
    if (state.value != WorkoutState.paused) return;
    final now = nowProvider();
    _pauses.add(WorkoutPause(start: _pausedAt!, end: now));
    _pausedAt = null;
    _lastResumedAt = now;
    _speedModel.reset();
    _lastSampleAt = null;
    state.value = WorkoutState.recording;
  }

  /// [at] sets the ride's end (default: now) — an automatic stop ends the
  /// ride at the last pedal stroke, not minutes later when it is detected.
  WorkoutResult stop({DateTime? at}) {
    final startedAt = _startedAt ?? nowProvider();
    final endedAt = at ?? nowProvider();
    if (state.value == WorkoutState.recording && _lastResumedAt != null) {
      _accumulatedActive += endedAt.difference(_lastResumedAt!);
    }
    final pausedAt = _pausedAt;
    if (state.value == WorkoutState.paused && pausedAt != null && endedAt.isAfter(pausedAt)) {
      _pauses.add(WorkoutPause(start: pausedAt, end: endedAt));
    }
    _timer?.cancel();
    _timer = null;
    final active = _accumulatedActive;
    final captured = List<WorkoutSample>.unmodifiable(samples);
    final pauses = List<WorkoutPause>.unmodifiable(_pauses);
    final shifts = _hasGearSource ? gearChanges.value : null;
    final screenshots = List<RideScreenshot>.unmodifiable(_screenshots);
    final summary = WorkoutSummary.fromSamples(
      captured,
      startedAt: startedAt,
      activeDuration: active,
      endedAt: endedAt,
      pauses: pauses,
      gearChanges: shifts,
      screenshots: screenshots,
      compareNames: _compareNames,
      compareMainNames: _compareMainNames,
    );
    final compareNames = Map<SensorQuantity, String>.unmodifiable(_compareNames);
    final compareMainNames = Map<SensorQuantity, String>.unmodifiable(_compareMainNames);
    _reset();
    return WorkoutResult(
      samples: captured,
      startedAt: startedAt,
      endedAt: endedAt,
      activeDuration: active,
      pauses: pauses,
      summary: summary,
      gearChanges: shifts,
      screenshots: screenshots,
      compareNames: compareNames,
      compareMainNames: compareMainNames,
    );
  }

  void _reset() {
    state.value = WorkoutState.idle;
    _startedAt = null;
    _lastResumedAt = null;
    _pausedAt = null;
    _pauses.clear();
    _screenshots.clear();
    _compareNames.clear();
    _compareMainNames.clear();
    _accumulatedActive = Duration.zero;
    elapsed.value = Duration.zero;
    live.value = null;
    _powerSum = 0;
    _powerCount = 0;
    _speedSum = 0;
    _speedCount = 0;
    samples.clear();
    _metrics = null;
    _unbindGears();
    _hasGearSource = false;
    gearChanges.value = 0;
  }

  void _onTick() {
    if (state.value != WorkoutState.recording) return;
    final m = _metrics;
    if (m == null) return;
    final now = nowProvider();
    final grade = m.gradePct?.call();
    int? compare(SensorQuantity quantity) {
      final value = m.compareValue?.call(quantity);
      if (value != null) {
        if (m.compareName?.call(quantity) case final name?) _compareNames[quantity] = name;
        if (m.mainName?.call(quantity) case final name?) _compareMainNames[quantity] = name;
      }
      return value;
    }

    final sample = WorkoutSample(
      timestamp: now,
      powerW: m.powerW.value,
      cadenceRpm: m.cadenceRpm.value,
      speedKph: _speedAt(now, m, grade),
      heartRateBpm: m.heartRateBpm.value,
      heartRateFromHealth: m.isHeartRateFromHealth?.call() ?? false,
      gear: m.gear?.value,
      gradePct: grade,
      comparePowerW: compare(SensorQuantity.power),
      compareHeartRateBpm: compare(SensorQuantity.heartRate),
      compareCadenceRpm: compare(SensorQuantity.cadence),
    );
    samples.add(sample);
    elapsed.value = _accumulatedActive + now.difference(_lastResumedAt!);
    if (sample.powerW case final p?) {
      _powerSum += p;
      _powerCount++;
    }
    if (sample.speedKph case final v?) {
      _speedSum += v;
      _speedCount++;
    }
    live.value = LiveRideStats(
      avgPowerW: _powerCount == 0 ? null : (_powerSum / _powerCount).round(),
      speedKph: sample.speedKph,
      distanceKm: _speedCount == 0 ? null : _speedSum / _speedCount * elapsed.value.inMilliseconds / 3600000,
    );
  }

  /// The ride's speed from power when the weight is known (flat without a
  /// grade, as in ERG); otherwise the source's own speed.
  double? _speedAt(DateTime now, TrainerMetrics m, double? gradePct) {
    final last = _lastSampleAt;
    _lastSampleAt = now;
    final power = m.powerW.value;
    final mass = m.massKg?.call();
    if (power == null || mass == null) return m.speedKph.value;
    final seconds = last == null ? tick.inMilliseconds / 1000 : now.difference(last).inMilliseconds / 1000;
    return _speedModel.step(powerW: power.toDouble(), gradePct: gradePct ?? 0, massKg: mass, seconds: seconds);
  }

  void dispose() {
    _timer?.cancel();
    _unbindGears();
    state.dispose();
    elapsed.dispose();
    gearChanges.dispose();
  }
}
