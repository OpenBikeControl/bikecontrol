import 'ride_upload_record.dart';
import 'dart:math' as math;

import 'elevation_track.dart';
import 'ride_screenshot.dart';
import 'workout_recorder.dart' show WorkoutPause;
import 'workout_sample.dart';

/// Power, heart rate, cadence and gear over a ride, bucketed for the summary
/// card and the details charts. Bucket `i` covers
/// `[i * stepSeconds, (i + 1) * stepSeconds)` from the ride's start; a bucket
/// without samples (a pause, a dropout) is null so the line breaks there.
///
/// Beside the buckets it keeps how many seconds were ridden at each gear,
/// power and heart rate, so time in gear and time in zone come from every
/// second rather than from bucket averages. Series added after the first
/// version are optional in the json.
class RideChart {
  final int stepSeconds;
  final List<int?> power;
  final List<int?> heartRate;
  final List<int?> cadence;

  /// The gear held longest in each bucket.
  final List<int?> gear;

  /// Paused stretches as (start, end) seconds from the ride's start.
  final List<(int, int)> pauses;

  /// Seconds ridden in each gear.
  final Map<int, int> gearSeconds;

  /// Altitude in metres at the end of each bucket, from 0 at the start
  /// ([ElevationTrack]); empty without a course from the trainer app.
  final List<double?> elevation;

  /// Average grade in each bucket, in %.
  final List<double?> grade;

  /// Metres climbed; null without a course.
  final double? ascentM;

  /// A second power meter's power per bucket, drawn over [power] to compare
  /// the two; empty without one.
  final List<int?> comparePower;

  final Map<int, int>? _powerSeconds;
  final Map<int, int>? _heartRateSeconds;

  const RideChart({
    required this.stepSeconds,
    required this.power,
    required this.heartRate,
    required this.pauses,
    this.cadence = const [],
    this.gear = const [],
    this.gearSeconds = const {},
    this.elevation = const [],
    this.grade = const [],
    this.ascentM,
    this.comparePower = const [],
    Map<int, int>? powerSeconds,
    Map<int, int>? heartRateSeconds,
  }) : _powerSeconds = powerSeconds,
       _heartRateSeconds = heartRateSeconds;

  /// TUNABLE. More points than a phone-width chart can show is wasted json.
  static const maxPoints = 360;
  static const minStepSeconds = 5;

  int get totalSeconds =>
      [power.length, heartRate.length, cadence.length, gear.length, elevation.length].reduce(math.max) * stepSeconds;

  bool get hasPower => power.any((v) => v != null && v > 0);
  bool get hasHeartRate => heartRate.any((v) => v != null && v > 0);
  bool get hasCadence => cadence.any((v) => v != null && v > 0);
  bool get hasGear => gear.any((v) => v != null);
  bool get hasElevation => elevation.any((v) => v != null);
  bool get hasComparePower => comparePower.any((v) => v != null && v > 0);

  /// Seconds ridden per watt (a ride spans a few hundred distinct values).
  /// A chart saved without it falls back to its buckets.
  Map<int, int> get powerSeconds => _powerSeconds ?? _fromBuckets(power, keep: (w) => w >= 0);

  /// Seconds ridden per bpm. A chart saved without it falls back to its
  /// buckets.
  Map<int, int> get heartRateSeconds => _heartRateSeconds ?? _fromBuckets(heartRate, keep: (h) => h > 0);

  Map<int, int> _fromBuckets(List<int?> values, {required bool Function(int) keep}) {
    final out = <int, int>{};
    for (final v in values) {
      if (v == null || !keep(v)) continue;
      out.update(v, (n) => n + stepSeconds, ifAbsent: () => stepSeconds);
    }
    return out;
  }

  static RideChart build(
    List<WorkoutSample> samples, {
    required DateTime startedAt,
    required Duration elapsed,
    List<WorkoutPause> pauses = const [],
  }) {
    final seconds = math.max(1, elapsed.inSeconds);
    final step = math.max(minStepSeconds, (seconds / maxPoints).ceil());
    final count = (seconds / step).ceil();
    final pSum = List<int>.filled(count, 0), pN = List<int>.filled(count, 0);
    final hSum = List<int>.filled(count, 0), hN = List<int>.filled(count, 0);
    final cSum = List<int>.filled(count, 0), cN = List<int>.filled(count, 0);
    final p2Sum = List<int>.filled(count, 0), p2N = List<int>.filled(count, 0);
    final gears = List<Map<int, int>>.generate(count, (_) => {});
    final altitudes = ElevationTrack.altitudes(samples);
    final elevation = List<double?>.filled(count, null);
    final gSum = List<double>.filled(count, 0), gN = List<int>.filled(count, 0);
    final gearSeconds = <int, int>{}, powerSeconds = <int, int>{}, heartRateSeconds = <int, int>{};
    void add(Map<int, int> m, int key) => m.update(key, (n) => n + 1, ifAbsent: () => 1);
    for (final (n, s) in samples.indexed) {
      final at = s.timestamp.difference(startedAt).inSeconds;
      if (at < 0) continue;
      final i = math.min(count - 1, at ~/ step);
      if (altitudes != null) elevation[i] = altitudes[n];
      if (s.gradePct case final g?) {
        gSum[i] += g;
        gN[i]++;
      }
      if (s.powerW case final p?) {
        pSum[i] += p;
        pN[i]++;
        if (p >= 0) add(powerSeconds, p);
      }
      if (s.heartRateBpm case final h? when h > 0) {
        hSum[i] += h;
        hN[i]++;
        add(heartRateSeconds, h);
      }
      if (s.cadenceRpm case final c?) {
        cSum[i] += c;
        cN[i]++;
      }
      if (s.comparePowerW case final p?) {
        p2Sum[i] += p;
        p2N[i]++;
      }
      if (s.gear case final g?) {
        add(gears[i], g);
        add(gearSeconds, g);
      }
    }
    // The gear held longest in the bucket; on a tie the later one.
    int? mostHeld(Map<int, int> held) {
      int? best;
      var most = 0;
      for (final MapEntry(key: g, value: n) in held.entries) {
        if (n >= most) (best, most) = (g, n);
      }
      return best;
    }

    double tenth(double v) => (v * 10).round() / 10;
    final anyCadence = cN.any((n) => n > 0);
    final anyGear = gearSeconds.isNotEmpty;
    final anyComparePower = p2N.any((n) => n > 0);
    return RideChart(
      stepSeconds: step,
      power: [for (var i = 0; i < count; i++) pN[i] == 0 ? null : (pSum[i] / pN[i]).round()],
      heartRate: [for (var i = 0; i < count; i++) hN[i] == 0 ? null : (hSum[i] / hN[i]).round()],
      cadence: anyCadence ? [for (var i = 0; i < count; i++) cN[i] == 0 ? null : (cSum[i] / cN[i]).round()] : const [],
      gear: anyGear ? [for (final held in gears) mostHeld(held)] : const [],
      elevation: altitudes == null ? const [] : [for (final e in elevation) e == null ? null : tenth(e)],
      grade: altitudes == null
          ? const []
          : [for (var i = 0; i < count; i++) gN[i] == 0 ? null : tenth(gSum[i] / gN[i])],
      ascentM: altitudes == null ? null : tenth(ElevationTrack.climb(altitudes).ascent),
      comparePower: anyComparePower
          ? [for (var i = 0; i < count; i++) p2N[i] == 0 ? null : (p2Sum[i] / p2N[i]).round()]
          : const [],
      pauses: [
        for (final p in pauses) (p.start.difference(startedAt).inSeconds, p.end.difference(startedAt).inSeconds),
      ],
      gearSeconds: gearSeconds,
      powerSeconds: powerSeconds,
      heartRateSeconds: heartRateSeconds,
    );
  }

  Map<String, Object?> toJson() {
    Map<String, int> counts(Map<int, int> m) => {for (final e in m.entries) '${e.key}': e.value};
    return {
      'step': stepSeconds,
      'power': power,
      'heartRate': heartRate,
      'pauses': [
        for (final p in pauses) [p.$1, p.$2],
      ],
      if (cadence.isNotEmpty) 'cadence': cadence,
      if (gear.isNotEmpty) 'gear': gear,
      if (gearSeconds.isNotEmpty) 'gearSeconds': counts(gearSeconds),
      if (elevation.isNotEmpty) 'elevation': elevation,
      if (grade.isNotEmpty) 'grade': grade,
      'ascent': ?ascentM,
      if (comparePower.isNotEmpty) 'comparePower': comparePower,
      if (_powerSeconds case final p?) 'powerSeconds': counts(p),
      if (_heartRateSeconds case final h?) 'heartRateSeconds': counts(h),
    };
  }

  static RideChart? fromJson(Object? raw) {
    if (raw is! Map) return null;
    List<int?> ints(Object? v) => v is List ? [for (final x in v) (x as num?)?.toInt()] : const [];
    List<double?> doubles(Object? v) => v is List ? [for (final x in v) (x as num?)?.toDouble()] : const [];
    Map<int, int>? counts(Object? v) => v is Map
        ? {
            for (final e in v.entries)
              if (int.tryParse('${e.key}') case final k?) k: (e.value as num).toInt(),
          }
        : null;
    return RideChart(
      stepSeconds: (raw['step'] as num?)?.toInt() ?? minStepSeconds,
      power: ints(raw['power']),
      heartRate: ints(raw['heartRate']),
      cadence: ints(raw['cadence']),
      gear: ints(raw['gear']),
      pauses: [
        if (raw['pauses'] case final List list)
          for (final p in list)
            if (p is List && p.length == 2) ((p[0] as num).toInt(), (p[1] as num).toInt()),
      ],
      gearSeconds: counts(raw['gearSeconds']) ?? const {},
      elevation: doubles(raw['elevation']),
      grade: doubles(raw['grade']),
      ascentM: (raw['ascent'] as num?)?.toDouble(),
      comparePower: ints(raw['comparePower']),
      powerSeconds: counts(raw['powerSeconds']),
      heartRateSeconds: counts(raw['heartRateSeconds']),
    );
  }
}

/// Aggregate metrics for one completed ride: averages, maxes, distance,
/// work and timing, plus where the ride has gone since (Health, a shared
/// .fit). Computed via [WorkoutSummary.fromSamples]; persisted as the
/// `.fit.json` sidecar. Every field added after the first version is
/// optional in the json, so rides saved by older builds still load.
class WorkoutSummary {
  final DateTime startedAt;

  /// Moving time: the ride minus its pauses.
  final Duration activeDuration;

  /// Null for rides saved before the end time was recorded.
  final DateTime? endedAt;
  final int avgPowerW;
  final int maxPowerW;
  final int avgCadenceRpm;
  final int maxCadenceRpm;
  final double avgSpeedKph;
  final double distanceKm;

  /// Whether anything reported speed. Without it there is no distance: a
  /// cadence sensor or a power meter alone cannot tell how far.
  final bool hasSpeed;
  final int avgHeartRateBpm;
  final int maxHeartRateBpm;
  final int sampleCount;

  /// Mechanical work in kJ (Ø power × moving time).
  final double workKj;

  /// Shifts (rear and front) during the ride; null without a gear source.
  final int? gearChanges;
  final String? trainerName;
  final String? appName;

  /// Started by the first pedal stroke rather than by hand.
  final bool autoStarted;
  final RideChart? chart;

  /// Already written to Apple Health / Health Connect.
  final bool savedToHealth;

  /// The Health sync identifier, kept so a retry replaces instead of
  /// duplicating.
  final String? healthSyncId;

  /// The .fit file was shared or saved somewhere.
  final bool fitExported;

  /// Uploads through a connected account, by service id (`strava`,
  /// `intervals`).
  final Map<String, RideUploadRecord> uploads;

  /// Screenshots BikeControl captured during the ride, oldest first.
  final List<RideScreenshot> screenshots;

  /// The main power against a second power meter recorded beside it; null
  /// without one.
  final PowerComparison? powerComparison;

  WorkoutSummary({
    required this.startedAt,
    required this.activeDuration,
    required this.avgPowerW,
    required this.maxPowerW,
    required this.avgCadenceRpm,
    required this.avgSpeedKph,
    required this.distanceKm,
    required this.avgHeartRateBpm,
    required this.maxHeartRateBpm,
    required this.sampleCount,
    this.endedAt,
    this.maxCadenceRpm = 0,
    bool? hasSpeed,
    double? workKj,
    this.gearChanges,
    this.trainerName,
    this.appName,
    this.autoStarted = false,
    this.chart,
    this.savedToHealth = false,
    this.healthSyncId,
    this.fitExported = false,
    this.uploads = const {},
    this.screenshots = const [],
    this.powerComparison,
  }) : hasSpeed = hasSpeed ?? avgSpeedKph > 0,
       workKj = workKj ?? avgPowerW * activeDuration.inSeconds / 1000;

  /// Start to end, pauses included.
  Duration get elapsedDuration {
    final end = endedAt;
    if (end == null) return activeDuration;
    final d = end.difference(startedAt);
    return d < activeDuration ? activeDuration : d;
  }

  /// The distance to show, or null when nothing measured speed.
  double? get shownDistanceKm => hasSpeed ? distanceKm : null;

  /// kcal burned ≈ kJ of work: the ~4.18 J/cal factor and ~24 % human
  /// efficiency cancel out (the usual cycling rule of thumb).
  double get energyKcal => workKj;

  WorkoutSummary copyWith({
    bool? savedToHealth,
    String? healthSyncId,
    bool? fitExported,
    Map<String, RideUploadRecord>? uploads,
  }) => WorkoutSummary(
    startedAt: startedAt,
    activeDuration: activeDuration,
    avgPowerW: avgPowerW,
    maxPowerW: maxPowerW,
    avgCadenceRpm: avgCadenceRpm,
    avgSpeedKph: avgSpeedKph,
    distanceKm: distanceKm,
    avgHeartRateBpm: avgHeartRateBpm,
    maxHeartRateBpm: maxHeartRateBpm,
    sampleCount: sampleCount,
    endedAt: endedAt,
    maxCadenceRpm: maxCadenceRpm,
    hasSpeed: hasSpeed,
    workKj: workKj,
    gearChanges: gearChanges,
    trainerName: trainerName,
    appName: appName,
    autoStarted: autoStarted,
    chart: chart,
    savedToHealth: savedToHealth ?? this.savedToHealth,
    healthSyncId: healthSyncId ?? this.healthSyncId,
    fitExported: fitExported ?? this.fitExported,
    uploads: uploads ?? this.uploads,
    screenshots: screenshots,
    powerComparison: powerComparison,
  );

  Map<String, Object?> toJson() => {
    'startedAt': startedAt.toUtc().toIso8601String(),
    'activeDurationSeconds': activeDuration.inSeconds,
    'avgPowerW': avgPowerW,
    'maxPowerW': maxPowerW,
    'avgCadenceRpm': avgCadenceRpm,
    'avgSpeedKph': avgSpeedKph,
    'distanceKm': distanceKm,
    'avgHeartRateBpm': avgHeartRateBpm,
    'maxHeartRateBpm': maxHeartRateBpm,
    'sampleCount': sampleCount,
    // Added with automatic ride recording; all optional on read.
    'version': 2,
    if (endedAt case final end?) 'endedAt': end.toUtc().toIso8601String(),
    'maxCadenceRpm': maxCadenceRpm,
    'hasSpeed': hasSpeed,
    'workKj': workKj,
    if (gearChanges case final g?) 'gearChanges': g,
    if (trainerName case final t?) 'trainerName': t,
    if (appName case final a?) 'appName': a,
    'autoStarted': autoStarted,
    if (chart case final c?) 'chart': c.toJson(),
    'savedToHealth': savedToHealth,
    if (healthSyncId case final id?) 'healthSyncId': id,
    'fitExported': fitExported,
    if (uploads.isNotEmpty) 'uploads': {for (final e in uploads.entries) e.key: e.value.toJson()},
    if (screenshots.isNotEmpty) 'screenshots': [for (final s in screenshots) s.toJson()],
    if (powerComparison case final c?) 'powerComparison': c.toJson(),
  };

  factory WorkoutSummary.fromJson(Map<String, Object?> j) => WorkoutSummary(
    startedAt: DateTime.parse(j['startedAt'] as String),
    activeDuration: Duration(seconds: (j['activeDurationSeconds'] as num).toInt()),
    avgPowerW: (j['avgPowerW'] as num).toInt(),
    maxPowerW: (j['maxPowerW'] as num).toInt(),
    avgCadenceRpm: (j['avgCadenceRpm'] as num).toInt(),
    avgSpeedKph: (j['avgSpeedKph'] as num).toDouble(),
    distanceKm: (j['distanceKm'] as num).toDouble(),
    avgHeartRateBpm: (j['avgHeartRateBpm'] as num).toInt(),
    maxHeartRateBpm: (j['maxHeartRateBpm'] as num).toInt(),
    sampleCount: (j['sampleCount'] as num).toInt(),
    endedAt: j['endedAt'] is String ? DateTime.parse(j['endedAt'] as String) : null,
    maxCadenceRpm: (j['maxCadenceRpm'] as num?)?.toInt() ?? 0,
    hasSpeed: j['hasSpeed'] as bool?,
    workKj: (j['workKj'] as num?)?.toDouble(),
    gearChanges: (j['gearChanges'] as num?)?.toInt(),
    trainerName: j['trainerName'] as String?,
    appName: j['appName'] as String?,
    autoStarted: j['autoStarted'] as bool? ?? false,
    chart: RideChart.fromJson(j['chart']),
    savedToHealth: j['savedToHealth'] as bool? ?? false,
    healthSyncId: j['healthSyncId'] as String?,
    fitExported: j['fitExported'] as bool? ?? false,
    uploads: RideUploadRecord.mapFromJson(j['uploads']),
    screenshots: RideScreenshot.listFromJson(j['screenshots']),
    powerComparison: PowerComparison.fromJson(j['powerComparison']),
  );

  factory WorkoutSummary.fromSamples(
    List<WorkoutSample> samples, {
    required DateTime startedAt,
    required Duration activeDuration,
    DateTime? endedAt,
    List<WorkoutPause> pauses = const [],
    int? gearChanges,
    String? trainerName,
    String? appName,
    bool autoStarted = false,
    List<RideScreenshot> screenshots = const [],
    String? comparePowerName,
  }) {
    int aggregate(int? Function(WorkoutSample) pick, {bool max = false}) {
      int n = 0;
      int acc = 0;
      int best = 0;
      for (final s in samples) {
        final v = pick(s);
        if (v == null) continue;
        acc += v;
        if (v > best) best = v;
        n++;
      }
      if (max) return best;
      return n == 0 ? 0 : (acc / n).round();
    }

    double mean(num? Function(WorkoutSample) pick) {
      int n = 0;
      double acc = 0;
      for (final s in samples) {
        final v = pick(s);
        if (v == null) continue;
        acc += v;
        n++;
      }
      return n == 0 ? 0 : acc / n;
    }

    final hasSpeed = samples.any((s) => s.speedKph != null);
    final avgSpeed = mean((s) => s.speedKph);
    final distanceKm = avgSpeed * (activeDuration.inSeconds / 3600.0);
    final workKj = mean((s) => s.powerW) * activeDuration.inSeconds / 1000;
    final end = endedAt ?? startedAt.add(activeDuration);

    return WorkoutSummary(
      startedAt: startedAt,
      activeDuration: activeDuration,
      endedAt: endedAt,
      avgPowerW: aggregate((s) => s.powerW),
      maxPowerW: aggregate((s) => s.powerW, max: true),
      avgCadenceRpm: aggregate((s) => s.cadenceRpm),
      maxCadenceRpm: aggregate((s) => s.cadenceRpm, max: true),
      avgSpeedKph: avgSpeed,
      distanceKm: distanceKm,
      hasSpeed: hasSpeed,
      avgHeartRateBpm: aggregate((s) => s.heartRateBpm),
      maxHeartRateBpm: aggregate((s) => s.heartRateBpm, max: true),
      sampleCount: samples.length,
      workKj: workKj,
      gearChanges: gearChanges,
      trainerName: trainerName,
      appName: appName,
      autoStarted: autoStarted,
      screenshots: screenshots,
      powerComparison: PowerComparison.fromSamples(samples, name: comparePowerName),
      chart: RideChart.build(samples, startedAt: startedAt, elapsed: end.difference(startedAt), pauses: pauses),
    );
  }
}

/// The main power (usually the trainer's) against a second power meter
/// (pedals or crank) recorded beside it. The difference is worked out only
/// over the seconds both reported, so a meter that joined late or dropped
/// out does not skew it.
class PowerComparison {
  const PowerComparison({
    required this.name,
    required this.avgW,
    required this.maxW,
    required this.pairedSeconds,
    required this.pairedMainAvgW,
    required this.pairedCompareAvgW,
  });

  /// The second meter's name; null when it was not known.
  final String? name;

  /// The second meter's average and peak over every second it reported.
  final int avgW;
  final int maxW;

  /// Seconds both the main power and the second meter reported.
  final int pairedSeconds;

  /// Both averages over those seconds only.
  final int pairedMainAvgW;
  final int pairedCompareAvgW;

  /// How far the main power reads above (+) or below (−) the second meter,
  /// in %; null without a paired second or with the meter at 0 W.
  double? get differencePct {
    if (pairedSeconds == 0 || pairedCompareAvgW == 0) return null;
    return (pairedMainAvgW - pairedCompareAvgW) / pairedCompareAvgW * 100;
  }

  /// Null when no sample has a second meter's reading.
  static PowerComparison? fromSamples(List<WorkoutSample> samples, {String? name}) {
    var n = 0, sum = 0, peak = 0;
    var paired = 0, mainSum = 0, compareSum = 0;
    for (final s in samples) {
      final p2 = s.comparePowerW;
      if (p2 == null) continue;
      n++;
      sum += p2;
      if (p2 > peak) peak = p2;
      if (s.powerW case final p?) {
        paired++;
        mainSum += p;
        compareSum += p2;
      }
    }
    if (n == 0) return null;
    return PowerComparison(
      name: name,
      avgW: (sum / n).round(),
      maxW: peak,
      pairedSeconds: paired,
      pairedMainAvgW: paired == 0 ? 0 : (mainSum / paired).round(),
      pairedCompareAvgW: paired == 0 ? 0 : (compareSum / paired).round(),
    );
  }

  Map<String, Object?> toJson() => {
    'name': ?name,
    'avgW': avgW,
    'maxW': maxW,
    'pairedSeconds': pairedSeconds,
    'pairedMainAvgW': pairedMainAvgW,
    'pairedCompareAvgW': pairedCompareAvgW,
  };

  static PowerComparison? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int i(String key) => (raw[key] as num?)?.toInt() ?? 0;
    return PowerComparison(
      name: raw['name'] as String?,
      avgW: i('avgW'),
      maxW: i('maxW'),
      pairedSeconds: i('pairedSeconds'),
      pairedMainAvgW: i('pairedMainAvgW'),
      pairedCompareAvgW: i('pairedCompareAvgW'),
    );
  }
}
