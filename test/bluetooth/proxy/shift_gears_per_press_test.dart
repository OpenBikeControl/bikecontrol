import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

/// A Shift Up/Down mapped to more than one gear per press (its stored
/// value) moves that many gears in one go on BikeControl's own virtual
/// shifting.
Future<void> main() async {
  await AppLocalizations.load(const Locale('en'));

  group('ProxyDevice.handleTrainerAction: gears per press', () {
    late ProxyDevice device;
    late FitnessBikeDefinition def;

    setUp(() {
      core.actionHandler = StubActions();
      device = ProxyDevice(BleDevice(deviceId: 'x', name: 'KICKR'));
      def = FitnessBikeDefinition(
        connectedDevice: device.scanResult,
        connectedDeviceServices: const [],
        data: ValueNotifier<String>(''),
      );
      device.emulator.debugSetActiveDefinition(def);
    });

    test('shift up by 2 jumps two gears', () {
      def.setTargetGear(5);
      final result = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp, value: 2);
      expect(result, isA<Ignored>());
      expect(def.currentGear.value, 7);
      expect(result.message, AppLocalizations.current.trainerShiftedUp(7));
    });

    test('shift down by 3 jumps three gears', () {
      def.setTargetGear(10);
      device.handleTrainerAction(ZwiftButtons.shiftUpLeft, InGameAction.shiftDown, value: 3);
      expect(def.currentGear.value, 7);
    });

    test('no value still shifts one gear', () {
      def.setTargetGear(5);
      device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp);
      expect(def.currentGear.value, 6);
    });

    test('stops at the top gear instead of overshooting', () {
      def.setTargetGear(def.maxGear - 1);
      final result = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp, value: 2);
      expect(def.currentGear.value, def.maxGear);
      expect(result.message, AppLocalizations.current.trainerShiftedUp(def.maxGear));
    });

    test('at the bottom gear says so', () {
      def.setTargetGear(1);
      final result = device.handleTrainerAction(ZwiftButtons.shiftUpLeft, InGameAction.shiftDown, value: 2);
      expect(def.currentGear.value, 1);
      expect(result.message, AppLocalizations.current.trainerAlreadyLowestGear);
    });

    test('in ERG steps the target as many times', () {
      def.setManualErgPower(150);
      final result = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp, value: 2);
      expect(result, isA<Success>());
      expect(def.ergTargetPower.value, 160);
    });
  });
}
