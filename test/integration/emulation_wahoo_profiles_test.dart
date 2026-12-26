import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_climb.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/bluetooth/emulation/emulation_profile.dart';
import 'package:bike_control/bluetooth/emulation/profiles/wahoo_profiles.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness/test_env.dart';

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late StubActions stubActions;

  core.connection.initialize();

  setUp(() async {
    await env.resetState();
    stubActions = StubActions();
    core.actionHandler = stubActions;
    core.emulation.reset();
    core.emulation.attach(env.ble);
  });

  tearDown(() async {
    await env.resetConnection();
  });

  Future<T> connect<T extends Object>(EmulationProfile profile) async {
    core.emulation.start(profile);
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<T>().isNotEmpty,
      description: '$T detected',
    );
    return core.connection.devices.whereType<T>().first;
  }

  test('Kickr Bike Shift: shift-up-right press performs shiftUpRight', () async {
    await connect<WahooKickrBikeShift>(wahooKickrBikeShiftProfile);
    final session = core.emulation.sessionFor('emulated:kickr-bike-shift')!;

    final button = session.inputs.whereType<EmulatedButton>().firstWhere((b) => b.label == 'Shift up right');
    button.onDown();
    button.onUp();

    await IntegrationEnv.waitFor(() => stubActions.performedActions.isNotEmpty, description: 'shift action');
    expect(
      stubActions.performedActions.map((a) => a.button),
      contains(WahooKickrShiftButtons.shiftUpRight),
    );
  });

  test('Climb: repeats the grade command until the Climb arrives, then stops', () async {
    final device = await connect<WahooKickrClimb>(wahooKickrClimbProfile);
    final session = core.emulation.sessionFor('emulated:kickr-climb')!;
    await IntegrationEnv.waitFor(() => device.direct, description: 'direct control chosen');

    await device.writeInclineRaw(500); // +5.00% → [0x30, 0x12, 0x14, 0x50]
    await IntegrationEnv.waitFor(() => device.inclineReported.value == 500, description: 'arrival reported');
    await IntegrationEnv.waitFor(
      () => session.peripheral.writes.last.value.length == 2 && session.peripheral.writes.last.value[1] == 0x09,
      description: 'stop write',
    );

    final grades = session.peripheral.writes.where((w) => w.value.length == 4).map((w) => w.value.toList());
    expect(grades, List.filled(3, [0x30, 0x12, 0x14, 0x50]));
    expect(session.writeLog.value, contains('Go to grade 5.0%'));
    expect(session.writeLog.value, contains('Stop'));
  });

  test('Headwind: setSpeed writes manual mode then the speed, both logged', () async {
    final device = await connect<WahooKickrHeadwind>(wahooKickrHeadwindProfile);
    final session = core.emulation.sessionFor('emulated:kickr-headwind')!;

    await device.setSpeed(50);

    await IntegrationEnv.waitFor(
      () => session.peripheral.writes.any((w) => w.value.length == 2 && w.value[0] == 0x02 && w.value[1] == 50),
      description: 'fan speed write',
    );
    expect(session.writeLog.value, contains('Manual mode'));
    expect(session.writeLog.value, contains('Fan speed 50%'));
  });
}
