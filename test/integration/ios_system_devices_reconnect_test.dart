import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/models/remembered_device.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

import 'harness/test_env.dart';

/// Answers `getSystemDevices` the way universal_ble does on iOS: it filters
/// the OS-connected peripherals by service (`retrieveConnectedPeripherals`),
/// but the results carry only the id and the GAP name — no services and no
/// manufacturer data (`UniversalBlePlugin.getSystemDevices`, darwin).
class _IosSystemDevicesPlatform extends FakeUniversalBlePlatform {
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

/// BikeControl's CoreBluetooth manager uses state restoration, so when iOS
/// ends the app in the background it keeps the Click V2 connected and hands it
/// back on the next launch. Connected, the Click no longer advertises, so the
/// scan never sees it, and `getSystemDevices` only reports it as "Zwift Click"
/// without the manufacturer data that tells left from right. It was dropped,
/// and BikeControl scanned for half an hour while the Click sat connected with
/// its LEDs off (support chat 02c2546e).
void main() async {
  final env = await IntegrationEnv.setUp();
  late _IosSystemDevicesPlatform ble;

  const clickId = '5B0F2E9C-1D7A-4C59-9E43-0A58D15A81BE';

  setUp(() async {
    await env.resetState();
    // The first test's connect remembers the Click under the canonical
    // (lower-case) id, and the repository outlives the prefs reset.
    await core.rememberedDevices.forget(clickId.toLowerCase());
    core.actionHandler = StubActions();
    ble = _IosSystemDevicesPlatform();
    UniversalBle.setInstance(ble);
  });

  tearDown(() async {
    await env.resetConnection();
    UniversalBle.setInstance(env.ble);
  });

  test('an OS-held Click V2 that was connected before is picked up again', () async {
    await core.rememberedDevices.remember(
      RememberedDevice(
        deviceId: clickId,
        name: 'Zwift Click',
        kind: RememberedDeviceKind.controller,
        lastConnected: DateTime(2026, 12, 1, 12, 50),
        services: [ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID.toLowerCase()],
        manufacturerData: [
          ManufacturerData(
            ZwiftConstants.ZWIFT_MANUFACTURER_ID,
            Uint8List.fromList([ZwiftConstants.CLICK_V2_LEFT_SIDE]),
          ),
        ],
      ),
    );
    ble.osConnected[clickId] = ('Zwift Click', [ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID]);

    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.any((d) => d is ZwiftClickV2LeftSide),
      description: 'Click V2 left side added from the system devices',
    );
  });

  test('an OS-held Zwift controller never connected before is still left alone', () async {
    ble.osConnected[clickId] = ('Zwift Click', [ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID]);

    await core.connection.performScanning();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(core.connection.devices.where((d) => d.toString().contains('Zwift')), isEmpty);
  });
}
