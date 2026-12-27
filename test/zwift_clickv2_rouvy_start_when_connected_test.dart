import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;

import 'integration/harness/test_env.dart';

/// A locked left Click V2 sends its unlock challenge a few seconds after it is
/// started, once more about 15 s later, and then no more. Started before Rouvy
/// is connected, both go out with nobody to answer them; Rouvy connecting half
/// a minute later finds only a stale one, and reconnecting the Click to get a
/// new one did not bring one on a rider's Windows PC (support chat 8fd2f690).
/// So with Rouvy selected the Click is started only once Rouvy is there.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  final challenge = Uint8List.fromList([0xFF, 0x03, 0x00, 0x0A, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16]);

  setUp(() async {
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    await core.settings.setClickV2OnboardingDone(true);
    core.settings.setTrainerApp(Rouvy());
    await core.settings.setZwiftMdnsEmulatorEnabled(true);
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

  bool isRideOn(Uint8List v) => listEquals(v.take(6).toList(), ZwiftConstants.RIDE_ON);
  Iterable<Uint8List> rideOns(FakePeripheral p) => p.writes.map((w) => w.value).where(isRideOn);

  Future<(ZwiftClickV2LeftSide, FakePeripheral)> connect() async {
    final session = core.emulation.start(zwiftClickV2LeftProfile);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<ZwiftClickV2LeftSide>().any((d) => d.clickDef != null && d.isConnected),
      description: 'Click V2 connected',
    );
    // Room for a start that would follow the connect.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return (core.connection.devices.whereType<ZwiftClickV2LeftSide>().single, session.peripheral);
  }

  test('a locked Click is not started before Rouvy is connected', () async {
    final (_, peripheral) = await connect();

    expect(rideOns(peripheral), isEmpty);
  });

  test('Rouvy connecting starts the Click, and its challenge goes to Rouvy without a reconnect', () async {
    final (click, peripheral) = await connect();
    final attempts = peripheral.connectAttempts;
    peripheral.writes.clear();

    core.rouvyMdnsEmulator.isConnected.value = true;

    await IntegrationEnv.waitFor(() => rideOns(peripheral).isNotEmpty, description: 'Click started');
    await click.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, challenge);
    expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, challenge);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(peripheral.connectAttempts, attempts);
  });

  test('with Rouvy already connected the Click is started on connect', () async {
    core.rouvyMdnsEmulator.isConnected.value = true;

    final (_, peripheral) = await connect();

    expect(rideOns(peripheral), isNotEmpty);
  });
}
