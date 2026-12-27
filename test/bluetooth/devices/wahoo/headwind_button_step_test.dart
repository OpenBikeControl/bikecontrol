import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// How far one Headwind speed up/down press moves the fan (issue #629):
/// 25% by default, finer on request.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  });

  WahooKickrHeadwind fan() =>
      WahooKickrHeadwind(BleDevice(deviceId: 'hw-1', name: 'HEADWIND'))..debugWriteSink = ((Uint8List b) async {});

  KeyPair press(InGameAction action) =>
      KeyPair(buttons: const [], physicalKey: null, logicalKey: null, inGameAction: action);

  Future<void> tap(WahooKickrHeadwind device, InGameAction action) =>
      device.handleKeypair(press(action), isKeyDown: true);

  test('steps 25% by default', () async {
    final device = fan();
    expect(device.buttonStep.value, 25);

    await tap(device, InGameAction.headwindSpeedInc);

    expect(device.speed.value, 25);
  });

  test('a 5% step moves the fan by 5% per press', () async {
    final device = fan();
    await device.setButtonStep(5);
    await device.setSpeed(50);

    await tap(device, InGameAction.headwindSpeedInc);
    expect(device.speed.value, 55);

    await tap(device, InGameAction.headwindSpeedDec);
    await tap(device, InGameAction.headwindSpeedDec);
    expect(device.speed.value, 45);
  });

  test('a 10% step stops at 0% and 100%', () async {
    final device = fan();
    await device.setButtonStep(10);
    await device.setSpeed(95);

    await tap(device, InGameAction.headwindSpeedInc);
    expect(device.speed.value, 100);

    await device.setSpeed(5);
    await tap(device, InGameAction.headwindSpeedDec);
    expect(device.speed.value, 0);
  });

  test('the cyclic actions wrap around with the chosen step', () async {
    final device = fan();
    await device.setButtonStep(10);
    await device.setSpeed(100);

    await tap(device, InGameAction.headwindSpeedCyclicInc);
    expect(device.speed.value, 0);

    await tap(device, InGameAction.headwindSpeedCyclicInc);
    expect(device.speed.value, 10);
  });

  test('the step is remembered', () async {
    final device = fan();
    await device.setButtonStep(10);

    expect(core.settings.getHeadwindButtonStep(), 10);
  });

  test('only the offered steps are taken', () async {
    final device = fan();
    await device.setButtonStep(7);

    expect(device.buttonStep.value, 25);
    expect(WahooKickrHeadwind.buttonSteps, [5, 10, 25]);
  });
}
