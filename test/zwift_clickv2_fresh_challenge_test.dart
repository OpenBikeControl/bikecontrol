import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_haptics.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/ble_definition.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;
import 'package:universal_ble/universal_ble.dart';

import 'integration/harness/test_env.dart';

/// The controller sends its unlock challenge once per connection. With a
/// stored unlock the app starts it right after connecting, so the challenge is
/// gone by the time Zwift connects to the bridge.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  setUp(() async {
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    await core.settings.setClickV2OnboardingDone(true);
    await core.settings.setUnlockWithZwift(true);
    core.actionHandler = StubActions()..supportedApp = Zwift();
    core.emulation.reset();
    core.emulation.attach(env.ble);
    zwiftReconnectPause = const Duration(milliseconds: 600);
  });

  tearDown(() async {
    zwiftUnlockInProgress.value = false;
    await env.resetConnection();
    for (final c in List.of(ftmsEmulator.composite.children)) {
      ftmsEmulator.composite.detach(c);
    }
  });

  Future<(ZwiftClickV2LeftSide, FakePeripheral)> connect() async {
    final session = core.emulation.start(zwiftClickV2LeftProfile);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<ZwiftClickV2LeftSide>().any((d) => d.clickDef != null),
      description: 'Click V2 connected',
    );
    await IntegrationEnv.waitFor(() => session.peripheral.writes.isNotEmpty, description: 'handshake');
    return (core.connection.devices.whereType<ZwiftClickV2LeftSide>().single, session.peripheral);
  }

  bool isRideOn(Uint8List v) => listEquals(v.take(6).toList(), ZwiftConstants.RIDE_ON);
  Iterable<Uint8List> rideOns(FakePeripheral p) => p.writes.map((w) => w.value).where(isRideOn);

  test('a spent challenge connects the controller again and leaves starting it to Zwift', () async {
    core.settings.setTrainerApp(MyWhoosh());
    zwiftUnlockInProgress.value = true;
    final (click, peripheral) = await connect();
    final spent = click.clickDef!;
    final attempts = peripheral.connectAttempts;
    peripheral.writes.clear();

    expect(spent.onChallengeSpent!(), isTrue);
    await IntegrationEnv.waitFor(
      () => click.isConnected && !identical(click.clickDef, spent),
      description: 'controller connected again',
    );
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(peripheral.connectAttempts, attempts + 1);
    expect(click.isConnected, isTrue);
    expect(core.connection.devices, contains(click), reason: 'the unlock page holds this very object');
    expect(rideOns(peripheral), isEmpty, reason: 'our own start would use up the new challenge as well');
    expect(ftmsEmulator.composite.children, contains(click.clickDef));
    expect(ftmsEmulator.composite.children, isNot(contains(spent)));
    expect(click.clickDef!.vendorMessage, isNull, reason: 'a challenge belongs to the connection it came on');

    // Not again and again.
    expect(click.clickDef!.onChallengeSpent!(), isFalse);

    // The rider gives up: the controller is started as on any other connect.
    zwiftUnlockInProgress.value = false;
    await IntegrationEnv.waitFor(() => rideOns(peripheral).isNotEmpty, description: 'RideOn after giving up');
  });

  // The definition that stays on the bridge while the controller reconnects
  // shares its service list with the link that is gone. Zwift goes on writing
  // to it in that window (support chat 754b86c5: five uncaught "Service for
  // Characteristic UUID 00000003 not recognized" errors), and an owner that
  // throws keeps the write from every owner attached after it.
  test('writes to the bridge while the controller reconnects for a challenge go nowhere', () async {
    core.settings.setTrainerApp(MyWhoosh());
    zwiftUnlockInProgress.value = true;
    final (click, _) = await connect();
    final spent = click.clickDef!;
    final later = _SyncRxOwner();
    ftmsEmulator.composite.attach(later);

    expect(spent.onChallengeSpent!(), isTrue);
    await IntegrationEnv.waitFor(() => !click.isConnected, description: 'controller away for a new challenge');
    expect(ftmsEmulator.composite.children, contains(spent), reason: 'it keeps its place for the new connection');

    final rideOn = [...ZwiftConstants.RIDE_ON, 0x02, 0x01];
    expect(
      () => ftmsEmulator.composite.onWriteRequest(FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, rideOn),
      returnsNormally,
    );
    expect(later.writes, [rideOn]);

    await IntegrationEnv.waitFor(
      () => click.isConnected && !identical(click.clickDef, spent),
      description: 'controller connected again',
    );
  });

  // MyWhoosh talks the Zwift protocol to a bridged trainer, so its RideOn
  // reaches the controller's definition on the same bridge. MyWhoosh never
  // unlocks a controller: reconnecting for a fresh challenge then only hands
  // the controller's start to a Zwift that is not there (support chat
  // ca79585c: the Ride V2 dropped 5 s after MyWhoosh connected and its
  // presses went nowhere from then on).
  test('no reconnect for a spent challenge while nothing is there to unlock it', () async {
    core.settings.setTrainerApp(MyWhoosh());
    final (click, peripheral) = await connect();
    final spent = click.clickDef!;
    final attempts = peripheral.connectAttempts;

    expect(spent.onChallengeSpent!(), isFalse);
    await Future<void>.delayed(zwiftReconnectPause + const Duration(milliseconds: 400));

    expect(peripheral.connectAttempts, attempts);
    expect(click.isConnected, isTrue);
    expect(click.clickDef, same(spent));
    expect(click.leavesHandshakeToZwift, isFalse);
  });

  test('with Zwift selected a spent challenge still connects the controller again', () async {
    core.settings.setTrainerApp(Zwift());
    final (click, peripheral) = await connect();
    final spent = click.clickDef!;
    final attempts = peripheral.connectAttempts;

    expect(spent.onChallengeSpent!(), isTrue);
    await IntegrationEnv.waitFor(
      () => click.isConnected && !identical(click.clickDef, spent),
      description: 'controller connected again',
    );
    expect(peripheral.connectAttempts, greaterThan(attempts));
  });

  // While an unlock page waits for Zwift, MyWhoosh, the selected app, connects
  // to the same bridge and its RideOn reaches the controller's definition as
  // well. Reconnecting the controller for it restarts the bridge, which drops
  // MyWhoosh, and leaves the controller to a Zwift that is not coming
  // (support chat 8371e96c). MyWhoosh follows its RideOn with a 0x12 write,
  // which Zwift never sends.
  group('while an unlock page waits for Zwift', () {
    final sync = FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID;
    final rideOn = [...ZwiftConstants.RIDE_ON, 0x02, 0x04];

    test('no reconnect for the RideOn of a client that is not Zwift', () async {
      core.settings.setTrainerApp(MyWhoosh());
      zwiftUnlockInProgress.value = true;
      final (click, peripheral) = await connect();
      final spent = click.clickDef!;
      final attempts = peripheral.connectAttempts;

      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, [0x00, 0x08, 0x00]);
      spent.onWriteRequest(sync, ZwiftHaptics.pattern(0x48));

      expect(spent.onChallengeSpent!(), isFalse);
      await Future<void>.delayed(zwiftReconnectPause + const Duration(milliseconds: 400));
      expect(peripheral.connectAttempts, attempts);
      expect(click.isConnected, isTrue);
      expect(click.clickDef, same(spent));
      expect(click.leavesHandshakeToZwift, isFalse);
    });

    test("Zwift's RideOn still connects the controller again", () async {
      core.settings.setTrainerApp(MyWhoosh());
      zwiftUnlockInProgress.value = true;
      final (click, _) = await connect();
      final spent = click.clickDef!;

      // A client that was not Zwift came first; Zwift connects after it.
      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, ZwiftHaptics.pattern(0x48));
      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, [0x00, 0x08, 0x00]);
      spent.onWriteRequest(sync, [0x3f, 0x08, 0x00, 0x10, 0x30, 0x22, 0x02, 0x28, 0x0d]);

      expect(spent.onChallengeSpent!(), isTrue);
      await IntegrationEnv.waitFor(
        () => click.isConnected && !identical(click.clickDef, spent),
        description: 'controller connected again',
      );
    });

    // The bridge serves several clients at once and does not say which one
    // wrote: MyWhoosh's vibration may come after Zwift's RideOn.
    test('a Zwift RideOn between MyWhoosh RideOn and its vibration still connects it again', () async {
      core.settings.setTrainerApp(MyWhoosh());
      zwiftUnlockInProgress.value = true;
      final (click, _) = await connect();
      final spent = click.clickDef!;

      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, ZwiftHaptics.pattern(0x48));

      expect(spent.onChallengeSpent!(), isTrue);
      await IntegrationEnv.waitFor(
        () => click.isConnected && !identical(click.clickDef, spent),
        description: 'controller connected again',
      );
    });

    test("Zwift's own vibrations do not make its RideOn another app's", () async {
      core.settings.setTrainerApp(MyWhoosh());
      zwiftUnlockInProgress.value = true;
      final (click, _) = await connect();
      final spent = click.clickDef!;

      spent.onWriteRequest(sync, rideOn);
      spent.onWriteRequest(sync, ZwiftHaptics.pattern(ZwiftHaptics.limitPattern));
      spent.onWriteRequest(sync, ZwiftHaptics.wave(ZwiftHaptics.rideShiftWave));

      expect(spent.onChallengeSpent!(), isTrue);
      await IntegrationEnv.waitFor(
        () => click.isConnected && !identical(click.clickDef, spent),
        description: 'controller connected again',
      );
    });
  });

  test('a challenge does not outlive the connection it came on', () async {
    core.settings.setTrainerApp(MyWhoosh());
    zwiftUnlockInProgress.value = true;
    final (click, _) = await connect();
    final challenge = Uint8List.fromList([0xFF, 0x03, 0x00, 0x0A, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16]);
    await click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
    expect(click.clickDef!.vendorMessage, challenge);

    final old = click.clickDef!;
    await click.handleServices(List.of(click.services!));
    expect(click.clickDef, isNot(same(old)));
    expect(click.clickDef!.vendorMessage, isNull);
  });
}

/// Another definition on the bridge that takes Zwift Sync writes.
class _SyncRxOwner extends BleDefinition {
  final List<List<int>> writes = [];

  @override
  List<String> get serviceUUIDs => [FtmsMdnsConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID];

  @override
  List<String> get advertiseServiceUUIDs => const [];

  @override
  List<BleCharacteristic> getCharacteristics(String serviceUUID) => [
    if (serviceUUID.toLowerCase() == serviceUUIDs.single.toLowerCase())
      BleCharacteristic(FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, const [CharacteristicProperty.write], []),
  ];

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) => writes.add(characteristicData);

  @override
  void onNotification(String characteristic, Uint8List bytes) {}
}
