import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

BleDevice _advert(String id, String name) =>
    BleDevice(deviceId: id, name: name, manufacturerDataList: const [], services: const []);

ZwiftRide _ride(String id) => ZwiftRide(_advert(id, 'Zwift Ride'));

ZwiftPlay _play(String id, ZwiftDeviceType side) => ZwiftPlay(_advert(id, 'Zwift Play'), deviceType: side);

ZwiftClickV2RightSide _rightPuck(String id) => ZwiftClickV2RightSide(_advert(id, 'Zwift Click'));

List<String> _offlineIds() => core.connection.offlineControllers.map((d) => d.uniqueId).toList();

/// A controller the rider only ever has one of at a time can come back under
/// a new Bluetooth id (iOS hands out a new one after a phone restore or a
/// Bluetooth reset). The entry remembered under the old id then sat beside
/// the live one as a second, sleeping card: "Zwift Ride: Wake it up" while
/// the Zwift Ride was connected and shifting.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.connection.devices.clear();
    core.connection.debugForgetOfflineControllers();
  });

  tearDown(() {
    core.connection.devices.clear();
    core.connection.debugForgetOfflineControllers();
  });

  test('a connected Zwift Ride hides the one remembered under an old id', () {
    core.connection.debugRememberController(_ride('old-ride'));
    core.connection.devices.add(_ride('new-ride')..isConnected = true);

    expect(_offlineIds(), isEmpty);
  });

  test('a Zwift Ride that is only found, not connected, does not hide the remembered one', () {
    // It may be the neighbour's: until it connects it proves nothing.
    core.connection.debugRememberController(_ride('old-ride'));
    core.connection.devices.add(_ride('new-ride'));

    expect(_offlineIds(), ['old-ride']);
  });

  test('the same Zwift Play side under an old id is hidden, the other side is not', () {
    core.connection.debugRememberController(_play('old-left', ZwiftDeviceType.playLeft));
    core.connection.debugRememberController(_play('right', ZwiftDeviceType.playRight));
    core.connection.devices.add(_play('new-left', ZwiftDeviceType.playLeft)..isConnected = true);

    expect(_offlineIds(), ['right']);
  });

  test('a second right Click V2 puck stays, since two of them can be used at once', () {
    core.connection.debugRememberController(_rightPuck('aa:02'));
    core.connection.devices.add(_rightPuck('aa:01')..isConnected = true);

    expect(_offlineIds(), ['aa:02']);
  });
}
