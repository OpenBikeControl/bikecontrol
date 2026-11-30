import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/services/zone_mode/zone_mode_engine.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/protocol/zp.pb.dart' hide TrainerMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// Zone mode over BikeControl's own trainer definition rather than a fake:
/// what a hold survives (a shift, a control request) and what ends it.
void main() {
  late ZoneModeController zone;
  late FitnessBikeDefinition def;
  late List<String> cues;

  void setUpEngine(FakeAsync async) {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.getInstance().then((prefs) {
      zone = ZoneModeController(() => prefs, ftpWatts: () => 250, proEnabled: () => true);
      zone.update(
        (_) => const ZoneModeConfig(enabled: true, floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 250),
      );
    });
    async.flushMicrotasks();
    def = FitnessBikeDefinition(
      connectedDevice: BleDevice(deviceId: 't', name: 'T'),
      connectedDeviceServices: const <BleService>[],
      data: ValueNotifier<String>(''),
    );
    final trainer = FitnessBikeZoneTrainer(def);
    cues = [];
    ZoneModeEngine(
      zone,
      trainer: () => trainer,
      canControl: () => true,
      onStepIn: (edge, watts) => cues.add('in:${edge.name}:$watts'),
      onHandBack: () => cues.add('out'),
    ).start();
  }

  void ride(FakeAsync async, int watts, {int rpm = 90, int seconds = 1}) {
    for (var i = 0; i < seconds; i++) {
      def.simulateTrainerSampleForTesting(cadence: rpm, powerW: watts);
      async.elapse(const Duration(seconds: 1));
    }
  }

  /// Below the floor until Zone mode holds it (ramp done).
  void stepIn(FakeAsync async) {
    ride(async, 90, seconds: 14);
    ride(async, 150, seconds: 3);
    expect(zone.status.value.phase, ZonePhase.enforcing);
    expect(def.ergTargetPower.value, 150);
  }

  test('a shift during the hold moves the gear for later and the hold runs on', () {
    fakeAsync((async) {
      setUpEngine(async);
      def.setTargetGear(10);
      stepIn(async);

      expect(def.shiftUp(keepErg: true), isTrue);
      ride(async, 150, seconds: 3);
      expect(zone.status.value.phase, ZonePhase.enforcing);
      expect(def.trainerMode.value, TrainerMode.ergMode);
      expect(def.ergTargetPower.value, 150);
      expect(cues, ['in:floor:150'], reason: 'no hand-back chime');

      ride(async, 150, seconds: ZoneModeConfig.defaultHoldSeconds);
      expect(zone.status.value.phase, ZonePhase.grace);
      expect(def.trainerMode.value, TrainerMode.simModeVirtualShifting);
      expect(def.currentGear.value, 11);
      def.dispose();
    });
  });

  test('a hold taken from plain SIM hands back to the gears once the rider shifted in it', () {
    fakeAsync((async) {
      setUpEngine(async);
      expect(def.trainerMode.value, TrainerMode.simMode);
      stepIn(async);
      def.shiftUp(keepErg: true);
      zone.release();
      expect(def.trainerMode.value, TrainerMode.simModeVirtualShifting);
      def.dispose();
    });
  });

  test('FTMS Request Control during the hold leaves it be', () {
    fakeAsync((async) {
      setUpEngine(async);
      def.setTargetGear(10);
      stepIn(async);
      def.onWriteRequest(FitnessBikeDefinition.FITNESS_MACHINE_CONTROL_POINT_UUID, const [0x00]);
      ride(async, 150, seconds: 3);
      expect(zone.status.value.phase, ZonePhase.enforcing);
      expect(def.trainerMode.value, TrainerMode.ergMode);
      def.dispose();
    });
  });

  test('the trainer app starting an ERG workout mid-hold keeps it when the hold would have ended', () {
    fakeAsync((async) {
      setUpEngine(async);
      def.setTargetGear(10);
      stepIn(async);
      def.debugProcessZwiftSyncForTesting([
        Opcode.TRAINER_CONFIG_SET.value,
        ...TrainerConfigSet(ergPower: 220).writeToBuffer(),
      ]);
      ride(async, 220, seconds: ZoneModeConfig.defaultHoldSeconds + 5);
      expect(zone.status.value.phase, ZonePhase.standby);
      expect(def.trainerMode.value, TrainerMode.ergMode, reason: 'the app\'s workout runs on');
      expect(cues, ['in:floor:150']);
      def.dispose();
    });
  });

  test('Power Lock letting go of the hold returns to the gears and counts as the hand-back', () {
    fakeAsync((async) {
      setUpEngine(async);
      def.setTargetGear(10);
      stepIn(async);
      ride(async, 0, rpm: 0, seconds: 5);
      expect(def.trainerMode.value, TrainerMode.simModeVirtualShifting);
      expect(def.currentGear.value, 10);
      expect(zone.status.value.phase, ZonePhase.grace);
      def.dispose();
    });
  });
}
