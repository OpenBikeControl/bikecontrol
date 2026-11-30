import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/services/zone_mode/zone_mode_engine.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart' show TrainerMode;
import 'package:shared_preferences/shared_preferences.dart';

/// A trainer as Zone mode sees it: what it reads, and what it asked for.
class FakeZoneTrainer implements ZoneTrainer {
  @override
  final ValueNotifier<int?> powerW = ValueNotifier(null);
  @override
  final ValueNotifier<int?> cadenceRpm = ValueNotifier(90);
  @override
  final ValueNotifier<TrainerMode> trainerMode = ValueNotifier(TrainerMode.simModeVirtualShifting);
  @override
  final ValueNotifier<int?> ergTargetPower = ValueNotifier(null);

  bool manual = false;
  @override
  bool get isManualErg => manual && trainerMode.value == TrainerMode.ergMode;

  final holds = <int>[];
  final handBacks = <bool>[];

  @override
  void hold(int watts) {
    holds.add(watts);
    ergTargetPower.value = watts;
    trainerMode.value = TrainerMode.ergMode;
    manual = true;
  }

  @override
  void handBack({required bool toVirtualShifting}) {
    handBacks.add(toVirtualShifting);
    ergTargetPower.value = null;
    manual = false;
    trainerMode.value = toVirtualShifting ? TrainerMode.simModeVirtualShifting : TrainerMode.simMode;
  }
}

void main() {
  late ZoneModeController zone;
  late FakeZoneTrainer trainer;
  late List<String> cues;

  Future<ZoneModeEngine> setUpEngine(
    FakeAsync async, {
    ZoneModeConfig config = const ZoneModeConfig(
      enabled: true,
      floorOn: true,
      ceilingOn: true,
      floorW: 150,
      ceilingW: 250,
    ),
    bool canControl = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    zone = ZoneModeController(() => prefs, ftpWatts: () => 250, proEnabled: () => true);
    await zone.update((_) => config);
    trainer = FakeZoneTrainer();
    cues = [];
    final engine = ZoneModeEngine(
      zone,
      trainer: () => trainer,
      canControl: () => canControl,
      onStepIn: (edge, watts) => cues.add('in:${edge.name}:$watts'),
      onHandBack: () => cues.add('out'),
    )..start();
    return engine;
  }

  // One second of riding at [watts] and [rpm].
  void ride(FakeAsync async, int watts, {int rpm = 90, int seconds = 1}) {
    for (var i = 0; i < seconds; i++) {
      trainer.powerW.value = watts;
      trainer.cadenceRpm.value = rpm;
      async.elapse(const Duration(seconds: 1));
    }
  }

  test('in range it only watches', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 200, seconds: 30);
      expect(zone.status.value.phase, ZonePhase.watching);
      expect(trainer.holds, isEmpty);
    });
  });

  test('below the floor for the trigger time it holds the floor, ramping up to it', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 200, seconds: 3);
      ride(async, 90, seconds: 15);
      expect(trainer.holds, isNotEmpty);
      // The ramp starts near what the rider rides, ends at the floor.
      expect(trainer.holds.first, lessThan(150));
      expect(trainer.holds.first, greaterThan(90));
      expect(trainer.holds.last, 150);
      expect(zone.status.value.phase, ZonePhase.enforcing);
      expect(zone.status.value.edge, ZoneEdge.floor);
      expect(zone.status.value.targetW, 150);
      expect(cues, ['in:floor:150']);
    });
  });

  test('not before the trigger time, and a dip back into range resets it', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 200, seconds: 3);
      ride(async, 90, seconds: 8);
      ride(async, 200, seconds: 4);
      ride(async, 90, seconds: 8);
      expect(trainer.holds, isEmpty);
    });
  });

  test('above the ceiling it sets the ceiling at once', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 400, seconds: 14);
      expect(trainer.holds, [250]);
      expect(zone.status.value.edge, ZoneEdge.ceiling);
    });
  });

  test('after the hold time it hands back to virtual shifting, then waits out the grace', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      expect(zone.status.value.phase, ZonePhase.enforcing);
      ride(async, 150, seconds: ZoneModeConfig.defaultHoldSeconds);
      expect(trainer.handBacks, [true], reason: 'came from SIM with gears, goes back to it');
      expect(zone.status.value.phase, ZonePhase.grace);
      expect(cues.last, 'out');

      // Below the floor again right away: grace first, then the trigger.
      ride(async, 90, seconds: ZoneModeTiming.graceSeconds - 1);
      expect(trainer.holds.where((w) => w == 150), hasLength(1));
      ride(async, 90, seconds: 15);
      expect(zone.status.value.phase, ZonePhase.enforcing);
    });
  });

  test('the countdown shows the time left', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      final first = zone.status.value.remaining!;
      ride(async, 150, seconds: 5);
      expect(zone.status.value.remaining, first - const Duration(seconds: 5));
    });
  });

  test('Back to SIM hands back early', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      zone.release();
      expect(trainer.handBacks, [true]);
      expect(zone.status.value.phase, ZonePhase.grace);
    });
  });

  test('plain SIM hands back to plain SIM', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      trainer.trainerMode.value = TrainerMode.simMode;
      ride(async, 90, seconds: 14);
      zone.release();
      expect(trainer.handBacks, [false]);
    });
  });

  test('stopping to pedal pauses and resets the timer', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 8);
      ride(async, 0, rpm: 0, seconds: 20);
      expect(zone.status.value.phase, ZonePhase.paused);
      expect(trainer.holds, isEmpty);
      ride(async, 90, seconds: 8);
      expect(trainer.holds, isEmpty, reason: 'the timer started over');
    });
  });

  test('a trainer that reports no cadence is never paused', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      for (var i = 0; i < 14; i++) {
        trainer.powerW.value = 90;
        trainer.cadenceRpm.value = null;
        async.elapse(const Duration(seconds: 1));
      }
      expect(trainer.holds, isNotEmpty);
    });
  });

  test('ERG it did not set puts it to sleep', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      trainer.trainerMode.value = TrainerMode.ergMode;
      trainer.ergTargetPower.value = 120;
      ride(async, 90, seconds: 30);
      expect(zone.status.value.phase, ZonePhase.standby);
      expect(trainer.holds, isEmpty);
    });
  });

  test('a rider who sets their own target takes over', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      trainer.ergTargetPower.value = 200; // the rider stepped the target
      ride(async, 200, seconds: 2);
      expect(zone.status.value.phase, ZonePhase.standby);
      expect(trainer.handBacks, isEmpty, reason: 'the ERG is the rider\'s now');
    });
  });

  test('ERG let go from elsewhere (Power Lock released) counts as handed back', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      trainer.ergTargetPower.value = null;
      trainer.manual = false;
      trainer.trainerMode.value = TrainerMode.simMode;
      ride(async, 0, rpm: 0, seconds: 1);
      expect(zone.status.value.phase, ZonePhase.grace);
    });
  });

  test('switching Zone mode off mid-hold hands back', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      zone.setEnabled(false);
      ride(async, 90, seconds: 1);
      expect(trainer.handBacks, [true]);
      expect(zone.status.value.phase, ZonePhase.off);
    });
  });

  group('off, without a range, or without control: nothing happens', () {
    for (final (name, config, canControl) in [
      ('off', const ZoneModeConfig(enabled: false, floorOn: true, floorW: 150), true),
      ('without a range', const ZoneModeConfig(enabled: true, floorOn: false, ceilingOn: false), true),
      ('without control', const ZoneModeConfig(enabled: true, floorOn: true, floorW: 150), false),
    ]) {
      test(name, () {
        fakeAsync((async) {
          setUpEngine(async, config: config, canControl: canControl);
          async.flushMicrotasks();
          ride(async, 90, seconds: 30);
          expect(trainer.holds, isEmpty);
          expect(zone.status.value.phase, ZonePhase.off);
        });
      });
    }
  });

  test('the trainer app setting its own ERG target mid-hold takes over, and the hold leaves it be', () {
    fakeAsync((async) {
      setUpEngine(async);
      async.flushMicrotasks();
      ride(async, 90, seconds: 14);
      expect(zone.status.value.phase, ZonePhase.enforcing);
      // The app's workout: still ERG, no longer the rider's (or Zone mode's)
      // target, and the app's own target is not published as the manual one.
      trainer.manual = false;
      ride(async, 150, seconds: ZoneModeConfig.defaultHoldSeconds + 5);
      expect(zone.status.value.phase, ZonePhase.standby);
      expect(trainer.handBacks, isEmpty, reason: 'the ERG is the app\'s now');
      expect(trainer.trainerMode.value, TrainerMode.ergMode);
      expect(cues, ['in:floor:150']);
    });
  });

  test('the trigger time comes from the settings', () {
    fakeAsync((async) {
      setUpEngine(
        async,
        config: const ZoneModeConfig(enabled: true, floorOn: true, floorW: 150, triggerSeconds: 30),
      );
      async.flushMicrotasks();
      ride(async, 90, seconds: 20);
      expect(trainer.holds, isEmpty);
      ride(async, 90, seconds: 15);
      expect(trainer.holds, isNotEmpty);
    });
  });
}
