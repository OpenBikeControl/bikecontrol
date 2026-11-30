import 'dart:async';

import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// The trainer as Zone mode needs it: what it reads, and the two things it
/// asks of it.
abstract class ZoneTrainer {
  ValueListenable<int?> get powerW;
  ValueListenable<int?> get cadenceRpm;
  ValueListenable<TrainerMode> get trainerMode;
  ValueListenable<int?> get ergTargetPower;

  /// ERG the rider (or Zone mode) set, rather than the trainer app.
  bool get isManualErg;

  /// Holds [watts] in ERG, sticky against the trainer app's terrain.
  void hold(int watts);

  /// Leaves ERG, back to virtual shifting when [toVirtualShifting].
  void handBack({required bool toVirtualShifting});
}

/// [ZoneTrainer] over BikeControl's own trainer connection.
class FitnessBikeZoneTrainer implements ZoneTrainer {
  FitnessBikeZoneTrainer(this.definition);

  final FitnessBikeDefinition definition;

  @override
  ValueListenable<int?> get powerW => definition.powerW;
  @override
  ValueListenable<int?> get cadenceRpm => definition.cadenceRpm;
  @override
  ValueListenable<TrainerMode> get trainerMode => definition.trainerMode;
  @override
  ValueListenable<int?> get ergTargetPower => definition.ergTargetPower;
  @override
  bool get isManualErg => definition.isManualErg;

  @override
  void hold(int watts) => definition.setManualErgPower(watts);

  /// Back to virtual shifting too when the rider shifted during the hold.
  @override
  void handBack({required bool toVirtualShifting}) => definition.exitErgMode(
    toVirtualShifting: toVirtualShifting || definition.resumesVirtualShiftingAfterErg,
  );
}

/// Zone mode at work: once a second it compares the rider's power, averaged
/// over [ZoneModeTiming.smoothingSeconds], with the range. Outside it for the
/// trigger time, it holds the crossed limit in ERG (ramping up to a floor,
/// straight to a ceiling) for the hold time, then hands back to the mode the
/// rider came from and waits out [ZoneModeTiming.graceSeconds].
///
/// It pauses while the rider is stopped, and sleeps while ERG it did not set
/// runs. If the rider moves its target or the trainer app takes ERG over,
/// the ERG is theirs from then on; if something else ends it (Power Lock letting go), that counts as the hand-
/// back. It publishes what it does on [ZoneModeController.status].
class ZoneModeEngine {
  ZoneModeEngine(
    this.zone, {
    required ZoneTrainer? Function() trainer,
    required bool Function() canControl,
    this.onStepIn,
    this.onHandBack,
  }) : _trainer = trainer,
       _canControl = canControl;

  final ZoneModeController zone;
  final ZoneTrainer? Function() _trainer;

  /// Whether BikeControl drives the trainer (not proxy mode).
  final bool Function() _canControl;

  /// Zone mode took over: which limit, at what wattage.
  final void Function(ZoneEdge edge, int watts)? onStepIn;

  /// Zone mode handed back to SIM (on time or early).
  final VoidCallback? onHandBack;

  /// Steps of the ramp up to a floor, one a second.
  static const int floorRampSteps = 3;

  Timer? _timer;

  // While enforcing.
  ZoneTrainer? _holding;
  ZoneEdge? _edge;
  int _limit = 0;
  int _target = 0;
  int _rampFrom = 0;
  int _rampStep = 0;
  int _remaining = 0;
  bool _resumeVirtualShifting = false;

  // While watching.
  final List<int> _samples = [];
  ZoneEdge? _outsideEdge;
  int _outsideSeconds = 0;
  int _graceLeft = 0;

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    zone.onRelease = release;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    if (zone.onRelease == release) zone.onRelease = null;
  }

  /// Hands back to SIM now, while holding a limit.
  void release() {
    if (_holding != null) _handBack();
  }

  void _publish(ZoneModeStatus status) {
    if (zone.status.value != status) zone.status.value = status;
  }

  void _resetWatch() {
    _samples.clear();
    _outsideEdge = null;
    _outsideSeconds = 0;
  }

  void _tick() {
    final trainer = _trainer();
    final config = zone.config;
    final range = zone.range;
    final active = trainer != null && config.enabled && range != null && zone.proEnabled && _canControl();

    final holding = _holding;
    if (holding != null) {
      if (!active || !identical(holding, trainer)) {
        // Switched off, or the trainer went away: let go of what we hold.
        _handBack(quiet: true);
        if (!active) {
          _off();
          return;
        }
      } else {
        _enforce(holding);
        return;
      }
    }

    if (!active) {
      _off();
      return;
    }

    if (trainer.trainerMode.value == TrainerMode.ergMode) {
      // ERG that is not ours: the trainer app's workout, Power Lock, the
      // rider's own target. Asleep until it is SIM again.
      _resetWatch();
      _graceLeft = 0;
      _publish(const ZoneModeStatus.standby());
      return;
    }

    if (_graceLeft > 0) {
      _graceLeft--;
      _resetWatch();
      _publish(
        _graceLeft > 0
            ? ZoneModeStatus.grace(remaining: Duration(seconds: _graceLeft))
            : const ZoneModeStatus.watching(),
      );
      return;
    }

    final cadence = trainer.cadenceRpm.value;
    if (cadence != null && cadence < ZoneModeTiming.pauseCadenceRpm) {
      _resetWatch();
      _publish(const ZoneModeStatus.paused());
      return;
    }

    final power = trainer.powerW.value;
    if (power != null) {
      _samples.add(power);
      if (_samples.length > ZoneModeTiming.smoothingSeconds) _samples.removeAt(0);
    }
    if (_samples.length < ZoneModeTiming.smoothingSeconds) {
      _publish(const ZoneModeStatus.watching());
      return;
    }
    final average = _samples.reduce((a, b) => a + b) ~/ _samples.length;
    final edge = switch (range) {
      ZoneRange(floorW: final f?) when average < f => ZoneEdge.floor,
      ZoneRange(ceilingW: final c?) when average > c => ZoneEdge.ceiling,
      _ => null,
    };
    if (edge == null) {
      _outsideEdge = null;
      _outsideSeconds = 0;
    } else if (edge == _outsideEdge) {
      _outsideSeconds++;
    } else {
      _outsideEdge = edge;
      _outsideSeconds = 1;
    }
    if (edge != null && _outsideSeconds >= config.triggerSeconds) {
      _stepIn(trainer, edge, edge == ZoneEdge.floor ? range.floorW! : range.ceilingW!, average);
      return;
    }
    _publish(const ZoneModeStatus.watching());
  }

  void _off() {
    _resetWatch();
    _graceLeft = 0;
    _publish(const ZoneModeStatus.off());
  }

  void _stepIn(ZoneTrainer trainer, ZoneEdge edge, int limit, int average) {
    _resetWatch();
    _holding = trainer;
    _edge = edge;
    _limit = limit;
    _resumeVirtualShifting = trainer.trainerMode.value == TrainerMode.simModeVirtualShifting;
    _remaining = zone.config.holdSeconds;
    if (edge == ZoneEdge.floor) {
      // Up to the floor over a few seconds from what the rider rides, so a
      // slow cadence is not met with the whole floor at once.
      _rampFrom = average.clamp(0, limit);
      _rampStep = 1;
      _target = _rampTarget();
    } else {
      _rampStep = floorRampSteps;
      _target = limit;
    }
    trainer.hold(_target);
    _publishHolding();
    onStepIn?.call(edge, limit);
  }

  int _rampTarget() => _rampFrom + ((_limit - _rampFrom) * _rampStep / floorRampSteps).round();

  void _enforce(ZoneTrainer trainer) {
    if (trainer.trainerMode.value != TrainerMode.ergMode || trainer.ergTargetPower.value == null) {
      // Let go from elsewhere (Power Lock released when the rider stopped,
      // the SIM / ERG switch): that was the hand-back.
      _holding = null;
      _startGrace();
      onHandBack?.call();
      return;
    }
    if (!trainer.isManualErg || trainer.ergTargetPower.value != _target) {
      // The rider set their own target, or the trainer app took ERG over
      // with its workout (its target need not show here): the ERG is theirs
      // now, and ending it would end their workout.
      _holding = null;
      _resetWatch();
      _publish(const ZoneModeStatus.standby());
      return;
    }
    _remaining--;
    if (_remaining <= 0) {
      _handBack();
      return;
    }
    if (_rampStep < floorRampSteps) {
      _rampStep++;
      _target = _rampTarget();
      trainer.hold(_target);
    }
    _publishHolding();
  }

  void _publishHolding() => _publish(
    ZoneModeStatus.enforcing(
      edge: _edge!,
      targetW: _limit,
      remaining: Duration(seconds: _remaining),
    ),
  );

  void _handBack({bool quiet = false}) {
    final trainer = _holding;
    _holding = null;
    if (trainer == null) return;
    trainer.handBack(toVirtualShifting: _resumeVirtualShifting);
    _startGrace();
    if (!quiet) onHandBack?.call();
  }

  void _startGrace() {
    _resetWatch();
    _graceLeft = ZoneModeTiming.graceSeconds;
    _publish(ZoneModeStatus.grace(remaining: Duration(seconds: _graceLeft)));
  }
}
