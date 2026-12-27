import 'package:bike_control/bluetooth/devices/tacx/tacx_alpine.dart';
import 'package:bike_control/bluetooth/emulation/emulation_profile.dart';
import 'package:bike_control/bluetooth/emulation/profiles/tacx_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness/test_env.dart';

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late StubActions stubActions;

  core.connection.initialize();

  setUp(() async {
    await env.resetState();
    stubActions = StubActions()..supportedApp = Zwift();
    core.actionHandler = stubActions;
    core.emulation.reset();
    core.emulation.attach(env.ble);
  });

  tearDown(() async {
    await env.resetConnection();
  });

  test('Alpine: steering fires rightSteer, nothing is written on connect, incline goes out', () async {
    final session = core.emulation.start(tacxAlpineProfile);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<TacxAlpine>().isNotEmpty,
      description: 'Alpine detected',
    );
    final device = core.connection.devices.whereType<TacxAlpine>().first;
    await IntegrationEnv.waitFor(() => device.isConnected, description: 'Alpine connected');

    void run(String label) =>
        session.inputs.whereType<EmulatedAction>().firstWhere((a) => a.label.startsWith(label)).run();
    run('Calibrate');
    run('Steer right');
    await IntegrationEnv.waitFor(
      () => stubActions.performedActions.any((a) => a.button == TacxAlpineButtons.rightSteer),
      timeout: const Duration(seconds: 3),
      description: 'alpine rightSteer performed',
    );

    expect(session.peripheral.writes, isEmpty);
    expect(await device.writeInclineRaw(600), isTrue);
    expect(session.peripheral.writes.last.value, [0x1b, 0x01, 0x58, 0x02]);
    expect(session.writeLog.value, contains('Set incline 6.0%'));
    await IntegrationEnv.waitFor(() => device.inclineReported.value == 600, description: 'incline reported');
  });
}
