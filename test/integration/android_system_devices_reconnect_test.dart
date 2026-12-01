import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/services/sensors/ble_sensor_source.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

import 'harness/test_env.dart';

/// Answers `getSystemDevices` the way universal_ble does on Android: it
/// filters the OS-connected devices by the services it discovered on them,
/// but the results carry only the id and the name — no services
/// (`UniversalBlePlugin.getSystemDevices`).
class _AndroidSystemDevicesPlatform extends FakeUniversalBlePlatform {
  /// deviceId → (name, services the device really has).
  final Map<String, (String, List<String>)> osConnected = {};

  @override
  Future<List<BleDevice>> getSystemDevices(List<String>? withServices) async {
    final wanted = (withServices ?? const <String>[]).map(BleUuidParser.string).toSet();
    return [
      for (final e in osConnected.entries)
        if (wanted.isEmpty || e.value.$2.map(BleUuidParser.string).any(wanted.contains))
          BleDevice(deviceId: e.key, name: e.value.$1),
    ];
  }
}

/// A ThinkRider XX02 that BikeControl held in its previous session stays
/// connected at the OS level after the app is closed (Android keeps the link
/// until Bluetooth is toggled), so it no longer advertises and the scan can
/// never find it. `getSystemDevices` is the only way back to it, but on
/// Android its result has no services, and a trainer whose name matches no
/// rule could not be classified from that. Support chat df3a4116: after
/// closing and reopening BikeControl the XX02 was never reconnected until the
/// phone was rebooted.
void main() async {
  final env = await IntegrationEnv.setUp();
  late _AndroidSystemDevicesPlatform ble;

  setUp(() async {
    await env.resetState();
    core.actionHandler = StubActions();
    ble = _AndroidSystemDevicesPlatform();
    UniversalBle.setInstance(ble);
  });

  tearDown(() async {
    await env.resetConnection();
    UniversalBle.setInstance(env.ble);
  });

  test('an OS-connected trainer reported without services is picked up again', () async {
    ble.osConnected['E1:79:26:7A:A7:8E'] = (
      'Think XX02-1023492',
      [
        FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID,
        FitnessBikeDefinition.FEC_BLE_SERVICE_UUID,
        BleSensorSource.cyclingPowerServiceUuid,
      ],
    );

    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.proxyDevices.any((d) => d.device.deviceId == 'E1:79:26:7A:A7:8E'),
      description: 'XX02 added from the system devices',
    );

    final trainer = core.connection.proxyDevices.firstWhere((d) => d.device.deviceId == 'E1:79:26:7A:A7:8E');
    expect(trainer.isSmartTrainer, isTrue);
  });

  test('an OS-connected bare power meter is still not taken for a trainer', () async {
    ble.osConnected['AA:BB:CC:DD:EE:FF'] = ('Unknown Crank 42', [BleSensorSource.cyclingPowerServiceUuid]);

    await core.connection.performScanning();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(core.connection.devices.whereType<ProxyDevice>(), isEmpty);
  });
}
