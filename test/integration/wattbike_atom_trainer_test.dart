import 'package:bike_control/bluetooth/devices/smart_bike/smart_bike_trainer.dart';
import 'package:bike_control/bluetooth/devices/wattbike/wattbike_atom.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/profiles/wattbike_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

import 'harness/test_env.dart';

/// A Wattbike Atom is one Bluetooth peripheral that is both a smart trainer
/// and the host of its shifters. Through the real Connection class it shows up
/// as a controller and as a trainer over one BLE connection, and BikeControl
/// only listens on the bike's own service — it never writes to it.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late StubActions stubActions;

  core.connection.initialize();

  setUp(() async {
    await env.resetState();
    stubActions = StubActions();
    core.actionHandler = stubActions;
  });

  tearDown(() async {
    await env.resetConnection();
  });

  late FakePeripheral bike;

  Future<WattbikeAtom> connectBike() async {
    bike = buildWattbikeAtom();
    env.ble.addPeripheral(bike);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<WattbikeAtom>().any((d) => d.isConnected),
      description: 'Atom connected as a controller',
    );
    await IntegrationEnv.waitFor(
      () => core.connection.proxyDevices.isNotEmpty,
      description: 'Atom listed as a trainer',
    );
    return core.connection.devices.whereType<WattbikeAtom>().single;
  }

  test('the Atom is both a controller and a trainer, over one connection', () async {
    final controller = await connectBike();

    final trainer = core.connection.proxyDevices.single;
    expect(trainer, isA<SmartBikeTrainer>());
    expect((trainer as SmartBikeTrainer).host, controller);
    expect(trainer.isSmartTrainer, isTrue);
    expect(core.connection.controllerDevices, [controller]);
    expect(bike.connectAttempts, 1);
  });

  test('the bike\'s service is listened to, never written to', () async {
    await connectBike();
    expect(bike.subscriptions, contains(WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID));
    expect(
      bike.writes.where((w) => w.characteristic.toLowerCase() == wattbikeAtomWriteCharacteristicUuid),
      isEmpty,
    );
  });

  test('a shifter button press is one action', () async {
    await connectBike();
    stubActions.performedActions.clear();
    env.ble.notify(
      bike.deviceId,
      WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID,
      wattbikeButtonFrame(wattbikePlus, wattbikeClick),
    );
    await IntegrationEnv.waitFor(() => stubActions.performedActions.isNotEmpty, description: 'shift action');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      stubActions.performedActions.map((a) => a.button).where((b) => b == WattbikeAtomButtons.plus),
      hasLength(1),
    );
  });

  test('the bike\'s gear reaches its trainer', () async {
    final controller = await connectBike();
    final trainer = core.connection.proxyDevices.single;
    final def = FitnessBikeDefinition(
      connectedDevice: trainer.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    trainer.debugAttachFitnessBike(def);
    addTearDown(() => trainer.debugAttachFitnessBike(null));

    env.ble.notify(bike.deviceId, WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID, wattbikeGearFrame(11));
    await IntegrationEnv.waitFor(() => controller.gear == 11, description: 'gear read');
    expect(def.trainerOwnGear.value!.gear, 11);
    expect(def.trainerOwnGear.value!.max, 22);
    expect(stubActions.performedActions, isEmpty, reason: 'the bike shifts itself; a gear is not a press');

    await core.connection.disconnect(controller, forget: false, persistForget: false);
    expect(def.trainerOwnGear.value, isNull);
  });
}
