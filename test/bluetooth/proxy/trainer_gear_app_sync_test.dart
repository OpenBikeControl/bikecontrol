import 'package:bike_control/bluetooth/devices/proxy/trainer_gear_app_sync.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/protocol/zp.pb.dart' hide TrainerMode;
import 'package:universal_ble/universal_ble.dart';

/// Zwift's side: reports its gear the way Zwift does, through the ratio of
/// that gear on its own 24-gear table.
void reportZwiftGear(FitnessBikeDefinition def, int gear) => def.debugProcessZwiftSyncForTesting([
  Opcode.TRAINER_CONFIG_SET.value,
  ...TrainerConfigSet(
    bikeSim: TrainerBikeSim(
      simulatedVirtualGearRatio: (FitnessBikeDefinition.defaultGearRatios[gear - 1] * 10000).round(),
    ),
  ).writeToBuffer(),
]);

void main() {
  late FitnessBikeDefinition def;
  late List<bool> presses;
  late int zwiftGear;
  var answers = true;
  var active = true;

  FitnessBikeDefinition make() => FitnessBikeDefinition(
    connectedDevice: BleDevice(deviceId: 't', name: 'Think XX02-1023492'),
    connectedDeviceServices: const [],
    data: ValueNotifier<String>(''),
  )..useTrainerOwnGears = (() => true);

  TrainerGearAppSync sync() => TrainerGearAppSync(
    definition: def,
    active: () => active,
    press: ({required bool up}) async {
      presses.add(up);
      if (!answers) return;
      // Zwift shifts and reports its new gear a moment later.
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        zwiftGear += up ? 1 : -1;
        reportZwiftGear(def, zwiftGear);
      });
    },
  );

  setUp(() {
    def = make();
    presses = [];
    zwiftGear = 12;
    answers = true;
    active = true;
  });

  test('targetFor: the same number while the trainer has no more gears than Zwift, else spread', () {
    expect(TrainerGearAppSync.targetFor(const TrainerOwnGear(gear: 6, min: 1, max: 11)), 6);
    expect(TrainerGearAppSync.targetFor(const TrainerOwnGear(gear: 25, min: 1, max: 25)), 24);
    // ThinkRider at 8 %: −20…+15 (36 gears). Lowest → 1, highest → 24.
    expect(TrainerGearAppSync.targetFor(const TrainerOwnGear(gear: -20, min: -20, max: 15)), 1);
    expect(TrainerGearAppSync.targetFor(const TrainerOwnGear(gear: 15, min: -20, max: 15)), 24);
    expect(TrainerGearAppSync.targetFor(const TrainerOwnGear(gear: 0, min: -20, max: 15)), 14);
  });

  test("presses Zwift one gear at a time until its gear matches the trainer's", () {
    fakeAsync((async) {
      final s = sync();
      reportZwiftGear(def, zwiftGear);
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 6, min: 1, max: 11));
      async.elapse(const Duration(seconds: 3));
      expect(zwiftGear, 6);
      expect(presses, List.filled(6, false));

      // The rider shifts up three on the trainer: three presses up, no more.
      presses.clear();
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 9, min: 1, max: 11));
      async.elapse(const Duration(seconds: 3));
      expect(zwiftGear, 9);
      expect(presses, [true, true, true]);
      s.dispose();
    });
  });

  test('a press Zwift missed is made up: the loop goes by the gear Zwift reports', () {
    fakeAsync((async) {
      final s = sync();
      reportZwiftGear(def, 12);
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 14, min: 1, max: 24));
      async.elapse(const Duration(seconds: 3));
      expect(zwiftGear, 14);
      // Zwift's gear moves on its own (a press it took from somewhere else).
      zwiftGear = 17;
      reportZwiftGear(def, 17);
      async.elapse(const Duration(seconds: 3));
      expect(zwiftGear, 14);
      s.dispose();
    });
  });

  test('gives up after three unanswered presses, until the trainer gear changes', () {
    fakeAsync((async) {
      answers = false;
      final s = sync();
      reportZwiftGear(def, 12);
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 6, min: 1, max: 11));
      async.elapse(const Duration(seconds: 20));
      expect(presses, hasLength(TrainerGearAppSync.maxUnanswered));
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 5, min: 1, max: 11));
      async.elapse(const Duration(seconds: 1));
      expect(presses, hasLength(TrainerGearAppSync.maxUnanswered + 1));
      s.dispose();
    });
  });

  test('nothing is pressed for another app, in ERG, or without the trainer gears in effect', () {
    fakeAsync((async) {
      active = false;
      final s = sync();
      reportZwiftGear(def, 12);
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 6, min: 1, max: 11));
      async.elapse(const Duration(seconds: 3));
      expect(presses, isEmpty);

      active = true;
      def.trainerModeForTesting = TrainerMode.ergMode;
      def.reportTrainerOwnGear(const TrainerOwnGear(gear: 7, min: 1, max: 11));
      async.elapse(const Duration(seconds: 3));
      expect(presses, isEmpty);
      s.dispose();
    });
  });
}
