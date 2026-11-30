import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/transporter/shared_peripheral.dart';
import 'package:universal_ble/universal_ble.dart';

import '../fakes/fake_ble_peripheral_platform.dart';
import '../integration/harness/test_env.dart';

const _deviceInfo = '0000180a-0000-1000-8000-00805f9b34fb';
const _battery = '0000180f-0000-1000-8000-00805f9b34fb';

/// iOS serves its own Device Information and Battery services to every
/// central. A second copy from BikeControl makes the phone list each twice,
/// which trainer apps (Rouvy) trip over.
Future<void> main() async {
  await IntegrationEnv.setUp();

  late FakeUniversalBlePeripheralPlatform fake;
  Set<String> hosted() => fake.services.map((s) => SharedPeripheral.normalize(s.uuid)).toSet();

  setUp(() {
    fake = FakeUniversalBlePeripheralPlatform();
    UniversalBlePeripheral.setInstance(fake);
  });

  tearDown(() {
    PeripheralServer.debugSystemHostsStandardServices = null;
    SharedPeripheral.debugReset();
  });

  test('where the system serves them, no second Device Information or Battery service', () async {
    PeripheralServer.debugSystemHostsStandardServices = true;
    final obc = OpenBikeControlBluetoothEmulator();
    await obc.startServer();

    expect(hosted(), contains(OpenBikeControlConstants.SERVICE_UUID));
    expect(hosted(), isNot(contains(_deviceInfo)));
    expect(hosted(), isNot(contains(_battery)));

    await obc.stopServer();
    expect(hosted(), isEmpty);
  });

  test('elsewhere BikeControl still serves Battery itself', () async {
    PeripheralServer.debugSystemHostsStandardServices = false;
    final obc = OpenBikeControlBluetoothEmulator();
    await obc.startServer();

    expect(hosted(), containsAll([OpenBikeControlConstants.SERVICE_UUID, _battery]));
    await obc.stopServer();
  });
}
