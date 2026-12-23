import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulation_manager.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/zwift_click_definition.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;

import 'integration/harness/test_env.dart';

/// Every change to what the bridge serves restarts it, and a restart drops the
/// trainer app's connection. A Click V2 whose Bluetooth link drops and comes
/// back must not cost Zwift its connection each time (one Zwift drop per Click
/// connect and disconnect, six in a minute on a flaky link).
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  const clickId = 'emulated:zwift-clickv2-left';
  var bridgeRestarts = 0;

  setUp(() async {
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    await core.settings.setClickV2OnboardingDone(true);
    await core.settings.setUnlockWithZwift(true);
    core.actionHandler = StubActions()..supportedApp = Zwift();
    core.settings.setTrainerApp(Zwift());
    core.emulation.reset();
    core.emulation.attach(env.ble);
    zwiftClickDefParkTime = const Duration(milliseconds: 800);
    bridgeRestarts = 0;
    restartZwiftBridge = () async => bridgeRestarts++;
  });

  tearDown(() async {
    releaseParkedClickDefs();
    ftmsEmulator.isConnected.value = false;
    await env.resetConnection();
    for (final c in List.of(ftmsEmulator.composite.children)) {
      ftmsEmulator.composite.detach(c);
    }
  });

  Future<(ZwiftClickV2LeftSide, EmulationSession)> connect() async {
    final session = core.emulation.start(zwiftClickV2LeftProfile);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<ZwiftClickV2LeftSide>().any((d) => d.isConnected && d.clickDef != null),
      description: 'Click V2 connected',
    );
    return (core.connection.devices.whereType<ZwiftClickV2LeftSide>().single, session);
  }

  /// The link drops, as a flaky Bluetooth connection does.
  Future<void> drop(EmulationSession session) async {
    session.dropConnection();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<ZwiftClickV2LeftSide>().every((d) => !d.isConnected),
      description: 'Click V2 dropped',
    );
  }

  /// The controller is found again: a new device object, as after any drop.
  ///
  /// Until then the dropped connection's definition holds its place: had it
  /// left, the bridge would have restarted already.
  Future<(ZwiftClickV2LeftSide, EmulationSession)> comeBack(ZwiftClickDefinition parked) async {
    expect(ftmsEmulator.composite.children, contains(parked), reason: 'parked until the Click is back');
    core.emulation.stop(clickId);
    return connect();
  }

  Iterable<ZwiftClickDefinition> clickDefsOnBridge() =>
      ftmsEmulator.composite.children.whereType<ZwiftClickDefinition>();

  test('a dropped Click keeps its place on the bridge, so the bridge does not restart', () async {
    final (click, session) = await connect();
    final def = click.clickDef!;
    expect(clickDefsOnBridge(), [def]);

    await drop(session);

    expect(clickDefsOnBridge(), [def], reason: 'taking it off would restart the bridge and drop Zwift');
    expect(bridgeRestarts, 0);
  });

  test('Zwift writing to a parked Click goes nowhere instead of throwing', () async {
    final (click, session) = await connect();
    final def = click.clickDef!;
    await drop(session);

    // Zwift keeps re-sending RideOn while the controller is away.
    expect(
      () => def.onWriteRequest(FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, 'RideOn'.codeUnits),
      returnsNormally,
    );
    expect(def.onReadRequest(FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID), completion(isEmpty));
  });

  test('coming back in time takes over its place without a restart once it is unlocked', () async {
    final (click, session) = await connect();
    final parked = click.clickDef!;
    await drop(session);
    // Unlocked within the last day: BikeControl starts it itself, Zwift is not needed.
    propPrefs.setZwiftClickV2LastUnlock(clickId, DateTime.now(), keyPrefix: 'clickV2');
    ftmsEmulator.isConnected.value = true;

    final (again, _) = await comeBack(parked);

    expect(clickDefsOnBridge(), [again.clickDef], reason: 'the new connection speaks for it on the bridge');
    expect(bridgeRestarts, 0);
  });

  test('coming back in time without Zwift on the bridge needs no restart either', () async {
    final (click, session) = await connect();
    final parked = click.clickDef!;
    await drop(session);

    final (again, _) = await comeBack(parked);

    expect(clickDefsOnBridge(), [again.clickDef]);
    expect(bridgeRestarts, 0, reason: 'Zwift starts it when it connects');
  });

  test('a locked Click coming back while Zwift is connected restarts the bridge once, so Zwift starts it', () async {
    final (click, session) = await connect();
    final parked = click.clickDef!;
    await drop(session);
    ftmsEmulator.isConnected.value = true;

    final (again, _) = await comeBack(parked);

    expect(clickDefsOnBridge(), [again.clickDef]);
    expect(bridgeRestarts, 1);
  });

  // MyWhoosh never answers the controller's challenge, so restarting the bridge
  // for it only drops MyWhoosh's trainer connection. In "restart every minute"
  // mode that happened once a minute: 0 W and ERG falling back to SIM (support
  // chat 7ff01948).
  for (final unlockWithZwift in [false, true]) {
    test(
      'a locked Click coming back while MyWhoosh is on the bridge does not restart it '
      '(${unlockWithZwift ? 'unlock with Zwift' : 'restart every minute'})',
      () async {
        await core.settings.setUnlockWithZwift(unlockWithZwift);
        core.actionHandler = StubActions()..supportedApp = MyWhoosh();
        core.settings.setTrainerApp(MyWhoosh());
        await Future<void>.delayed(Duration.zero);

        final (click, session) = await connect();
        final parked = click.clickDef!;
        await drop(session);
        ftmsEmulator.isConnected.value = true;

        final (again, _) = await comeBack(parked);

        expect(clickDefsOnBridge(), [again.clickDef]);
        expect(bridgeRestarts, 0, reason: 'no Zwift there to start it, and MyWhoosh would lose the trainer');
      },
    );
  }

  test('a Click that stays away leaves the bridge once its time is up', () async {
    final (_, session) = await connect();
    await drop(session);
    expect(clickDefsOnBridge(), isNotEmpty);

    await IntegrationEnv.waitFor(() => clickDefsOnBridge().isEmpty, description: 'parked definition released');
  });

  test('disconnecting the Click on purpose takes it off the bridge right away', () async {
    final (click, _) = await connect();

    await core.connection.disconnect(click, forget: false, persistForget: false);

    expect(clickDefsOnBridge(), isEmpty);
  });

  test('switching to an app that takes no controller on the bridge lets a parked Click go', () async {
    final (_, session) = await connect();
    await drop(session);

    core.settings.setTrainerApp(Rouvy());
    await Future<void>.delayed(Duration.zero);

    expect(clickDefsOnBridge(), isEmpty);
  });
}
