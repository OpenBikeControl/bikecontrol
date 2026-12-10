import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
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
}
