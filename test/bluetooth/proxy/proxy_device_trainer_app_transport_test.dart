// A bridge started over WiFi for one trainer app must not stay on WiFi when the
// rider switches to an app that only finds trainers over Bluetooth (FulGaz,
// Biketerra): that app can never see it, and nothing but a reconnect used to
// move it. A fresh connect already folds WiFi into Bluetooth for such an app
// (see proxy_device_saved_retrofit_mode_test.dart); a trainer-app change while
// connected has to land on the same transport.
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/biketerra.dart';
import 'package:bike_control/utils/keymap/apps/fulgaz.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/emulators/dircon_emulator.dart' show RetrofitMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> seed({required String target, String? savedMode}) async {
    SharedPreferences.setMockInitialValues({
      'last_target': target,
      if (savedMode != null) 'retrofit_mode_KICKR CORE A88A': savedMode,
    });
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  }

  ProxyDevice smartTrainerIn(RetrofitMode mode) => ProxyDevice(
    BleDevice(
      deviceId: 'kickr',
      name: 'KICKR CORE A88A',
      services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
    ),
  )..setRetrofitMode(mode);

  test('a WiFi bridge moves to Bluetooth when the app changes to FulGaz', () async {
    await seed(target: 'otherDevice', savedMode: 'wifi');
    core.settings.setTrainerApp(MyWhoosh());
    final device = smartTrainerIn(RetrofitMode.wifi);

    core.settings.setTrainerApp(FulGaz());
    await device.onTrainerAppChanged();

    expect(device.retrofitMode.value, RetrofitMode.bluetooth);
  });

  test('a WiFi Proxy on a smart trainer moves to Bluetooth for a Bluetooth-only app', () async {
    await seed(target: 'otherDevice', savedMode: 'proxy');
    core.settings.setTrainerApp(MyWhoosh());
    final device = smartTrainerIn(RetrofitMode.proxy);

    core.settings.setTrainerApp(Biketerra());
    await device.onTrainerAppChanged();

    expect(device.retrofitMode.value, RetrofitMode.bluetooth);
  });

  test('an app that finds trainers over WiFi keeps the WiFi bridge', () async {
    await seed(target: 'otherDevice', savedMode: 'wifi');
    core.settings.setTrainerApp(FulGaz());
    final device = smartTrainerIn(RetrofitMode.wifi);

    core.settings.setTrainerApp(MyWhoosh());
    await device.onTrainerAppChanged();

    expect(device.retrofitMode.value, RetrofitMode.wifi);
  });

  test('a Bluetooth bridge is left alone', () async {
    await seed(target: 'otherDevice', savedMode: 'bluetooth');
    core.settings.setTrainerApp(MyWhoosh());
    final device = smartTrainerIn(RetrofitMode.bluetooth);

    core.settings.setTrainerApp(FulGaz());
    await device.onTrainerAppChanged();

    expect(device.retrofitMode.value, RetrofitMode.bluetooth);
  });

  test('on the same device WiFi stays, since a Bluetooth bridge is invisible there', () async {
    await seed(target: 'thisDevice', savedMode: 'wifi');
    core.settings.setTrainerApp(MyWhoosh());
    final device = smartTrainerIn(RetrofitMode.wifi);

    core.settings.setTrainerApp(Biketerra());
    await device.onTrainerAppChanged();

    expect(device.retrofitMode.value, RetrofitMode.wifi);
  });
}
