import 'package:bike_control/bluetooth/devices/cycplus/cycplus_bc2_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/ble_definition.dart';
import 'package:prop/emulators/transporter/bluetooth_transporter.dart';
import 'package:prop/emulators/transporter/shared_peripheral.dart';
import 'package:prop/prop.dart' show CycplusBc2Emulator;
import 'package:universal_ble/universal_ble.dart';

import '../fakes/fake_ble_peripheral_platform.dart';
import '../integration/harness/test_env.dart';

const _ftms = '00001826-0000-1000-8000-00805f9b34fb';
const _ftmsControlPoint = '00002ad9-0000-1000-8000-00805f9b34fb';
const _deviceInformation = '0000180a-0000-1000-8000-00805f9b34fb';
const _battery = '0000180f-0000-1000-8000-00805f9b34fb';

/// The phone's one BLE peripheral serves several roles at once: the trainer
/// bridge, the OpenBikeControl controller, the CYCPLUS BC2 shifter and the
/// Zwift controller emulator. One role stopping, failing or advertising must
/// never break another.
Future<void> main() async {
  await IntegrationEnv.setUp();

  late FakeUniversalBlePeripheralPlatform fake;
  final alerts = <String>[];
  final sub = core.connection.actionStream.listen((n) {
    if (n is AlertNotification) alerts.add(n.alertMessage);
  });
  tearDownAll(sub.cancel);

  Set<String> hosted() => fake.services.map((s) => SharedPeripheral.normalize(s.uuid)).toSet();
  Set<String> advertised() => fake.advertisedServices.map(SharedPeripheral.normalize).toSet();
  final obcService = SharedPeripheral.normalize(OpenBikeControlConstants.SERVICE_UUID);
  final bc2Service = SharedPeripheral.normalize(CycplusBc2Emulator.SERVICE_UUID);

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  setUp(() {
    fake = FakeUniversalBlePeripheralPlatform();
    UniversalBlePeripheral.setInstance(fake);
    PeripheralServer.debugSystemHostsStandardServices = false;
    alerts.clear();
  });

  tearDown(() {
    SharedPeripheral.debugReset();
    PeripheralServer.debugSystemHostsStandardServices = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('a stopped controller role stays stopped', () {
    test('restarting its advertisement does nothing once it stopped', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      await obc.stopServer();

      await obc.restartAdvertising();

      expect(fake.advertising, isFalse);
      expect(hosted(), isNot(contains(obcService)));
      expect(SharedPeripheral.othersAdvertise('probe'), isFalse, reason: 'no stale advertised entry');
    });

    test('an "already started" recovery does nothing once it stopped', () async {
      final bc2 = CycplusBc2BluetoothEmulator();
      await bc2.startServer();
      await bc2.stopServer();

      expect(await bc2.recoverIfAlreadyAdvertising('Advertising has already started'), isFalse);
      expect(fake.advertising, isFalse);
      expect(SharedPeripheral.othersAdvertise('probe'), isFalse);
    });

    test('a stopped role no longer reacts to advertising errors', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      await obc.stopServer();
      final calls = fake.startAdvertisingCalls;

      fake.updateAdvertisingState(
        BlePeripheralAdvertisingStateChanged(PeripheralAdvertisingState.error, 'Advertising has already started'),
      );
      await settle();

      expect(fake.startAdvertisingCalls, calls);
      expect(alerts.where((a) => a.contains('OpenBikeControl failed to advertise')), isEmpty);
      expect(SharedPeripheral.othersAdvertise('probe'), isFalse);
    });

    test('a role stopped while the bridge hands the advertisement back is not re-registered', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      final bc2 = CycplusBc2BluetoothEmulator();
      await obc.startServer();
      await bc2.startServer();
      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();

      // The bridge stops and hands the advertisement back to OBC and BC2 —
      // while OBC is being stopped.
      final bridgeStop = bridge.stop();
      final obcStop = obc.stopServer();
      await Future.wait([bridgeStop, obcStop]);

      expect(SharedPeripheral.advertisedServices('probe', const []).map(SharedPeripheral.normalize), [bc2Service]);
      expect(advertised(), isNot(contains(obcService)));
      await bc2.stopServer();
    });

    test('a start that fails leaves nothing behind', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      fake.addServiceError = PlatformException(code: 'failed', message: 'GATT server unavailable');

      await expectLater(obc.startServer(), throwsA(isA<PlatformException>()));

      expect(obc.isStarted.value, isFalse);
      expect(SharedPeripheral.isProtected(obcService), isFalse);
      expect(SharedPeripheral.othersAdvertise('probe'), isFalse);
    });
  });

  group("one role's advertising error is not another's", () {
    test("the bridge's failed advertisement doesn't warn about OpenBikeControl", () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();

      fake.updateAdvertisingState(
        BlePeripheralAdvertisingStateChanged(PeripheralAdvertisingState.error, 'Data too large'),
      );
      await settle();

      expect(alerts.where((a) => a.contains('OpenBikeControl failed to advertise')), isEmpty);
      await bridge.stop();
      await obc.stopServer();
    });

    test('"already started" is recovered once, by the role that advertised', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      final bc2 = CycplusBc2BluetoothEmulator();
      await obc.startServer();
      await bc2.startServer();
      final calls = fake.startAdvertisingCalls;

      fake.updateAdvertisingState(
        BlePeripheralAdvertisingStateChanged(PeripheralAdvertisingState.error, 'Advertising has already started'),
      );
      await settle();

      expect(fake.startAdvertisingCalls, calls + 1);
      await obc.stopServer();
      await bc2.stopServer();
    });

    test("another role's error leaves the bridge's advertisement alone", () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();
      final calls = fake.startAdvertisingCalls;

      fake.updateAdvertisingState(
        BlePeripheralAdvertisingStateChanged(PeripheralAdvertisingState.error, 'Advertising has already started'),
      );
      await settle();

      expect(fake.startAdvertisingCalls, calls, reason: 'the bridge advertised last; OBC must not replace it');
      await bridge.stop();
      await obc.stopServer();
    });
  });

  group('Windows: every advertised UUID needs a hosted service', () {
    test('a stopping role drops its UUID from the advertisement before its service', () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();

      bool? stillAdvertisedAtRemoval;
      fake.onRemoveService = (uuid) {
        if (SharedPeripheral.normalize(uuid) == obcService) {
          stillAdvertisedAtRemoval = SharedPeripheral.advertisedServices(
            'probe',
            const [],
          ).map(SharedPeripheral.normalize).contains(obcService);
        }
      };
      await obc.stopServer();

      expect(stillAdvertisedAtRemoval, isFalse);
      await bridge.stop();
    });

    test('the bridge starts while a controller role is mid-stop', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      fake.requireHostedAdvertisedServices = true;
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();

      // trainer_setup stops OBC without awaiting it, then the bridge starts.
      final stopping = obc.stopServer();
      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();
      await stopping;

      expect(fake.advertising, isTrue);
      await bridge.stop();
    });

    test("a controller role leaves out another role's UUID that isn't hosted", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      fake.requireHostedAdvertisedServices = true;
      SharedPeripheral.setAdvertisedServices('stopping-role', ['1826']);
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();

      expect(fake.advertising, isTrue);
      expect(advertised(), {obcService});
      await obc.stopServer();
    });
  });

  group('Device Information and Battery are shared', () {
    test('OpenBikeControl and BC2 both start (Android rejects a second addService)', () async {
      fake.rejectDuplicateServices = true;
      final obc = OpenBikeControlBluetoothEmulator();
      final bc2 = CycplusBc2BluetoothEmulator();

      await obc.startServer();
      await bc2.startServer();

      expect(hosted(), containsAll([obcService, bc2Service, _deviceInformation, _battery]));
      await obc.stopServer();
      await bc2.stopServer();
    });

    test("stopping one keeps the other's Device Information and Battery, also through the bridge", () async {
      fake.rejectDuplicateServices = true;
      final obc = OpenBikeControlBluetoothEmulator();
      final bc2 = CycplusBc2BluetoothEmulator();
      await obc.startServer();
      await bc2.startServer();

      await bc2.stopServer();
      expect(hosted(), containsAll([_deviceInformation, _battery]));

      final bridge = BluetoothTransporter(definition: _TrainerDef());
      await bridge.start();
      await bridge.stop();
      expect(hosted(), containsAll([obcService, _deviceInformation, _battery]));

      await obc.stopServer();
      expect(hosted(), isEmpty);
    });
  });

  group('the Zwift emulator next to the other roles', () {
    test("stopping it keeps the other roles' services", () async {
      final obc = OpenBikeControlBluetoothEmulator();
      await obc.startServer();
      await core.zwiftEmulator.startAdvertising(() {});

      await core.zwiftEmulator.stopAdvertising();

      expect(hosted(), containsAll([obcService, _deviceInformation, _battery]));
      expect(hosted(), isNot(contains(SharedPeripheral.normalize(ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID))));
      await obc.stopServer();
    });

    test("once it stops, the bridge's Zwift characteristic is the bridge's again", () async {
      final def = _ZwiftBridgeDef();
      final bridge = BluetoothTransporter(definition: def);
      await bridge.start(advertise: false);
      await core.zwiftEmulator.startAdvertising(() {});
      await core.zwiftEmulator.stopAdvertising();

      fake.centralWrite('zwift', ZwiftConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, [0x01]);

      expect(def.writes, [
        [0x01],
      ]);
      await bridge.stop();
    });
  });

  test("OpenBikeControl stays connected when another central disconnects", () async {
    final obc = OpenBikeControlBluetoothEmulator();
    await obc.startServer();
    fake.centralWrite('biketerra', OpenBikeControlConstants.APPINFO_CHARACTERISTIC_UUID, [
      OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
      0x01,
      9,
      ...'biketerra'.codeUnits,
      0,
      0,
    ]);
    expect(obc.connectedApp.value?.appId, 'biketerra');

    fake.updateConnectionState(BlePeripheralConnectionStateChanged('other-central', false));
    await settle();

    expect(obc.connectedApp.value?.appId, 'biketerra');
    expect(obc.isConnected.value, isTrue);

    fake.updateConnectionState(BlePeripheralConnectionStateChanged('biketerra', false));
    await settle();
    expect(obc.connectedApp.value, isNull);
    await obc.stopServer();
  });
}

class _TrainerDef extends BleDefinition {
  @override
  List<String> get serviceUUIDs => const [_ftms];

  @override
  List<String> get advertiseServiceUUIDs => const ['0x1826'];

  @override
  List<BleCharacteristic> getCharacteristics(String serviceUUID) => serviceUUID.toLowerCase() == _ftms
      ? [
          BleCharacteristic(_ftmsControlPoint, [CharacteristicProperty.write], []),
        ]
      : const [];

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) {}

  @override
  void onNotification(String characteristic, Uint8List bytes) {}
}

/// A bridge definition that serves the Zwift sync characteristic too, as the
/// bridge's Zwift definitions do.
class _ZwiftBridgeDef extends _TrainerDef {
  final writes = <List<int>>[];

  @override
  List<BleCharacteristic> getCharacteristics(String serviceUUID) => serviceUUID.toLowerCase() == _ftms
      ? [
          BleCharacteristic(_ftmsControlPoint, [CharacteristicProperty.write], []),
          BleCharacteristic(ZwiftConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, [CharacteristicProperty.write], []),
        ]
      : const [];

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) => writes.add(characteristicData);
}
