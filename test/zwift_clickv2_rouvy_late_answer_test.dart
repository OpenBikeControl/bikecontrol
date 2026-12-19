import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;

import 'integration/harness/test_env.dart';

/// Rouvy's answer reached the left Click 38 s after its last challenge: the
/// Click sent no presses, yet asked for no unlock on its next connection
/// (support chat 5d263f85). So it is connected again once after the answer.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  final challenge = Uint8List.fromList([0xFF, 0x03, 0x00, 0x0A, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16]);
  final answer = Uint8List.fromList([0xFF, 0x04, 0x00, 0x0A, 0x15, 0x5B, 0x9A, 0x50, 0xAF, 0xDF, 0x47, 0x41, 0xCA]);
  final settle = zwiftUnlockSettleTime;
  final pause = zwiftReconnectPause;

  setUp(() async {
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
    zwiftUnlockSettleTime = const Duration(milliseconds: 100);
  });

  tearDown(() async {
    core.rouvyMdnsEmulator.isConnected.value = false;
    await env.resetConnection();
    zwiftReconnectPause = pause;
    zwiftUnlockSettleTime = settle;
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
  Iterable<Uint8List> values(FakePeripheral p) => p.writes.map((w) => w.value);
  Future<void> receiveChallenge(ZwiftClickV2LeftSide click) =>
      click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
  void rouvyAnswers(Uint8List reply) => core.rouvyMdnsEmulator.clickEmulator.onAuthResponse!(reply);
  Future<void> settled() => Future<void>.delayed(const Duration(milliseconds: 1500));

  test("Rouvy's answer connects the Click again once and starts it", () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click);
    final attempts = peripheral.connectAttempts;
    peripheral.writes.clear();

    rouvyAnswers(answer);
    await IntegrationEnv.waitFor(
      () => peripheral.connectAttempts == attempts + 1 && click.isConnected && values(peripheral).any(isRideOn),
      description: 'Click connected again and started',
    );

    expect(values(peripheral).first, answer, reason: 'the answer goes out before the link is closed');
    expect(core.connection.devices, contains(click));
    expect(click.isPersistedUnlocked, isTrue);

    // The answer did not take: the new challenge goes to Rouvy, whose new
    // answer is written without another reconnect.
    await receiveChallenge(click);
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, challenge);
    peripheral.writes.clear();
    rouvyAnswers(answer);
    await settled();
    expect(values(peripheral), [answer]);
    expect(peripheral.connectAttempts, attempts + 1);
  });

  test('a short answer does not reconnect the Click', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click);
    final attempts = peripheral.connectAttempts;

    rouvyAnswers(Uint8List.fromList([0xFF, 0x04, 0x00]));
    await settled();

    expect(peripheral.connectAttempts, attempts);
  });

  test('a Click removed right after the answer stays away', () async {
    final (click, peripheral) = await connect();
    await receiveChallenge(click);
    final attempts = peripheral.connectAttempts;

    rouvyAnswers(answer);
    await core.connection.disconnect(click, forget: true, persistForget: true);
    await settled();

    expect(peripheral.connectAttempts, attempts);
    expect(core.connection.devices, isNot(contains(click)));
  });

  test('the log names the controller a press came from', () async {
    final (click, _) = await connect();
    expect(
      ButtonNotification(device: click, buttonsClicked: [ZwiftButtons.shiftUpLeft]).toString(),
      'Buttons: Shift Up Left (Zwift Click V2 (left))',
    );
  });
}
