import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/tacx.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('road feel is offered to TrainingPeaks Virtual only', () async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    final device = ProxyDevice(BleDevice(deviceId: 'x', name: 'Tacx Neo 2T 1234'));
    final def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    addTearDown(def.dispose);
    device.debugWireGears(def);

    core.settings.setTrainerApp(TrainingPeaks());
    expect(def.offerRoadFeel!(), isTrue);

    for (final app in [Rouvy(), Zwift()]) {
      core.settings.setTrainerApp(app);
      expect(def.offerRoadFeel!(), isFalse, reason: app.name);
    }
  });

  for (final (name, expected) in [
    ('Tacx Neo 2T 1234', true),
    ('TACX NEO 9999', true),
    ('Tacx Neo Bike 12345', true),
    ('Tacx Flux 2 1234', false),
    ('KICKR CORE 1EB7', false),
    (null, false),
  ]) {
    test('road feel in Zwift, $name: $expected', () async {
      SharedPreferences.setMockInitialValues({});
      core.settings.prefs = await SharedPreferences.getInstance();
      await core.shiftingConfigs.init();
      core.actionHandler = StubActions();
      final device = ProxyDevice(BleDevice(deviceId: 'x', name: name));
      final def = FitnessBikeDefinition(
        connectedDevice: device.scanResult,
        connectedDeviceServices: const [],
        data: ValueNotifier<String>(''),
      );
      addTearDown(def.dispose);
      device.debugWireGears(def);

      core.settings.setTrainerApp(Zwift());
      expect(def.zwiftRoadFeel!(), expected);
      for (final app in [Rouvy(), TrainingPeaks()]) {
        core.settings.setTrainerApp(app);
        expect(def.zwiftRoadFeel!(), isFalse, reason: app.name);
      }
    });
  }

  test('the Tacx Trainer Service is presented to Tacx Training only', () async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    final device = ProxyDevice(BleDevice(deviceId: 'x', name: 'Tacx Neo 2T 1234'));
    final def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    addTearDown(def.dispose);
    device.debugWireGears(def);

    core.settings.setTrainerApp(Tacx());
    expect(def.offerTacxTrainerService!(), isTrue);
    expect(def.offerRoadFeel!(), isFalse);

    for (final app in [Rouvy(), Zwift(), TrainingPeaks()]) {
      core.settings.setTrainerApp(app);
      expect(def.offerTacxTrainerService!(), isFalse, reason: app.name);
    }
  });
}
