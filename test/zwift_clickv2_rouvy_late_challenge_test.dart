import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;

import 'integration/harness/test_env.dart';

/// With Rouvy selected BikeControl starts the locked left Click as soon as it
/// connects, so the Click sends its one challenge of the connection right
/// away. A Rouvy that connects to the controller endpoint minutes later only
/// gets that old challenge replayed, answers it, and the Click stays locked
/// (support chat 7c6ccdef). Same cause as the Zwift case in
/// zwift_clickv2_fresh_challenge_test.dart.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  final challenge = Uint8List.fromList([0xFF, 0x03, 0x00, 0x0A, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16]);

  final answer = Uint8List.fromList([0xFF, 0x04, 0x00, 0x0A, 0x15, 0x5B, 0x9A, 0x50, 0xAF, 0xDF, 0x47, 0x41, 0xCA]);

  setUp(() async {
    rouvyChallengeWindow = const Duration(seconds: 10);
    rouvyHandshakeTime = const Duration(seconds: 5);
    zwiftChallengeRestartInterval = const Duration(minutes: 2);
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    await core.settings.setClickV2OnboardingDone(true);
    core.settings.setTrainerApp(Rouvy());
    core.actionHandler = StubActions()..supportedApp = Rouvy();
    core.emulation.reset();
    core.emulation.attach(env.ble);
    core.rouvyMdnsEmulator.isConnected.value = false;
    core.rouvyMdnsEmulator.clickEmulator.clearChallenge();
    zwiftReconnectPause = const Duration(milliseconds: 600);
  });

  tearDown(() async {
    core.rouvyMdnsEmulator.isConnected.value = false;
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

  Future<void> receiveChallenge(ZwiftClickV2LeftSide click, {required Duration ago}) async {
    await click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
    click.debugSetChallengeAt(DateTime.now().subtract(ago));
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, challenge);
  }

  test('Rouvy connecting after the challenge went stale connects the Click again and starts it', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click, ago: const Duration(minutes: 4));
    final attempts = peripheral.connectAttempts;
    peripheral.writes.clear();

    core.rouvyMdnsEmulator.isConnected.value = true;

    await IntegrationEnv.waitFor(
      () => peripheral.connectAttempts == attempts + 1 && click.isConnected && rideOns(peripheral).isNotEmpty,
      description: 'Click connected again and started',
    );
    expect(core.connection.devices, contains(click));
    expect(
      core.rouvyMdnsEmulator.clickEmulator.pendingChallenge,
      isNull,
      reason: 'the old challenge belongs to the old connection; the new one is relayed when it comes',
    );

    // Rouvy reconnecting soon after does not restart the Click again.
    await receiveChallenge(click, ago: const Duration(minutes: 4));
    core.rouvyMdnsEmulator.isConnected.value = false;
    core.rouvyMdnsEmulator.isConnected.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(peripheral.connectAttempts, attempts + 1);
  });

  test('a challenge from half a minute ago is held back and replaced', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click, ago: const Duration(seconds: 38));
    final attempts = peripheral.connectAttempts;

    core.rouvyMdnsEmulator.isConnected.value = true;

    // At once: Rouvy's handshake, which fetches it, follows within moments.
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, isNull);
    await IntegrationEnv.waitFor(
      () => peripheral.connectAttempts == attempts + 1 && click.isConnected,
      description: 'Click connected again',
    );

    // Its new challenge goes to Rouvy, and the answer unlocks it in place.
    await click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, challenge);
    core.rouvyMdnsEmulator.clickEmulator.onAuthResponse!(answer);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(click.isUnlocked.value, isTrue);
    expect(peripheral.connectAttempts, attempts + 1);
  });

  test('a challenge nobody fetched in time is taken off the endpoint', () async {
    rouvyChallengeWindow = const Duration(milliseconds: 100);
    rouvyHandshakeTime = const Duration(milliseconds: 100);
    final (click, _) = await connect();
    await receiveChallenge(click, ago: Duration.zero);

    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, isNull);
  });

  test('Rouvy back too soon for another reconnect gets a new challenge later', () async {
    zwiftChallengeRestartInterval = const Duration(seconds: 3);
    final (click, peripheral) = await connect();
    await receiveChallenge(click, ago: const Duration(seconds: 38));
    final attempts = peripheral.connectAttempts;
    core.rouvyMdnsEmulator.isConnected.value = true;
    await IntegrationEnv.waitFor(
      () => peripheral.connectAttempts == attempts + 1 && click.isConnected && click.clickDef != null,
      description: 'Click connected again',
    );

    await receiveChallenge(click, ago: const Duration(seconds: 38));
    core.rouvyMdnsEmulator.isConnected.value = false;
    core.rouvyMdnsEmulator.isConnected.value = true;
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, isNull);
    expect(peripheral.connectAttempts, attempts + 1);

    await IntegrationEnv.waitFor(
      () => peripheral.connectAttempts == attempts + 2,
      description: 'Click connected once more',
    );
  });

  test('a fresh challenge is answered as it is: no reconnect', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click, ago: const Duration(seconds: 5));
    final attempts = peripheral.connectAttempts;

    core.rouvyMdnsEmulator.isConnected.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(peripheral.connectAttempts, attempts);
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, challenge);
  });

  test('an unlocked Click is left alone', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click, ago: const Duration(minutes: 4));
    click.isUnlocked.value = true;
    final attempts = peripheral.connectAttempts;

    core.rouvyMdnsEmulator.isConnected.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(peripheral.connectAttempts, attempts);
  });

  test('with Zwift selected a Rouvy connection changes nothing', () async {
    core.settings.setTrainerApp(Zwift());
    core.actionHandler = StubActions()..supportedApp = Zwift();
    final (click, peripheral) = await connect();
    await click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
    click.debugSetChallengeAt(DateTime.now().subtract(const Duration(minutes: 4)));
    final attempts = peripheral.connectAttempts;

    core.rouvyMdnsEmulator.isConnected.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(peripheral.connectAttempts, attempts);
  });
}
