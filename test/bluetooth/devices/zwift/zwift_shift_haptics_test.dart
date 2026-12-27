// The controller vibrates for what a press did to the gear, not for the press.
import 'dart:async';
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_haptics.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play_fw2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../../integration/harness/test_env.dart';

class _Ble extends FakeUniversalBlePlatform {
  final writes = <Uint8List>[];
  Completer<void>? block;

  @override
  Future<void> writeValue(String deviceId, String service, String characteristic, Uint8List value, BleOutputProperty p) {
    writes.add(value);
    return block?.future ?? Future.value();
  }
}

class _Actions extends StubActions {
  ActionResult result = const Success('', button: null);

  @override
  Future<ActionResult> performAction(
    ControllerButton button, {
    bool isKeyDown = true,
    bool isKeyUp = false,
    ButtonTrigger trigger = ButtonTrigger.singleClick,
  }) async => result;
}

/// Pro, so holding a shifter repeats it.
class _ProRide extends ZwiftRide {
  _ProRide(super.scanResult);

  @override
  bool get isProEnabledForRepeat => true;
}

T _connected<T extends ZwiftDevice>(T device) {
  final rx = BleCharacteristic(ZwiftConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID.toLowerCase(), [], []);
  device
    ..customService = BleService(ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID.toLowerCase(), [rx])
    ..syncRxCharacteristic = rx;
  return device;
}

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late _Ble ble;
  late _Actions actions;
  late ZwiftRide ride;

  final up = [0x12, 0x12, 0x0C, 0x0A, 0x0A, 0x08, 0x01, 0x10, 0x00, 0x22, 0x04, 0, 30, 30, 0];
  final down = [...up]..[6] = 0x00;

  setUp(() async {
    await env.resetState();
    ble = _Ble();
    UniversalBle.setInstance(ble);
    actions = _Actions()..supportedApp = Zwift();
    core.actionHandler = actions;
    await core.settings.setVibrationEnabled(true);
    ride = _connected(ZwiftRide(BleDevice(deviceId: 'ride', name: 'Zwift Ride')));
  });

  test('Play firmware 2 uses the Play vibration strength', () {
    final play = ZwiftPlayFw2(BleDevice(deviceId: 'play2', name: 'Zwift Play'));
    expect(play.shiftHapticWave, ZwiftHaptics.playShiftWave);
  });

  Future<void> press(ZwiftDevice device, ControllerButton button) async {
    await device.performClick([button]);
    await pumpEventQueue();
  }

  test('pattern bytes match the command the controllers have always been sent', () {
    expect(ZwiftHaptics.pattern(0x20), [0x12, 0x12, 0x08, 0x0A, 0x06, 0x08, 0x02, 0x10, 0x00, 0x18, 0x20]);
  });

  test('a delivered shift plays the shift wave: harder right, easier left', () async {
    await press(ride, ZwiftButtons.shiftUpRight);
    await press(ride, ZwiftButtons.shiftDownLeft);
    expect(ble.writes, [up, down]);
  });

  test('a virtual shift counts although its result is Ignored', () async {
    actions.result = const Ignored('', button: null, shiftCue: ShiftCue.up);
    await press(ride, ZwiftButtons.shiftUpRight);
    expect(ble.writes, [up]);
  });

  test('no gear left plays the limit pattern on the side of the direction', () async {
    actions.result = const Ignored('', button: null, shiftCue: ShiftCue.limit);
    await press(ride, ZwiftButtons.shiftUpRight);
    await press(ride, ZwiftButtons.shiftDownLeft);
    expect(ble.writes, [
      ZwiftHaptics.pattern(0x20, side: ZwiftHapticSide.right),
      ZwiftHaptics.pattern(0x20, side: ZwiftHapticSide.left),
    ]);
  });

  test('a press that shifted nothing stays still', () async {
    actions.result = const Error('', button: null);
    await press(ride, ZwiftButtons.shiftUpRight);
    actions.result = const Ignored('', button: null);
    await press(ride, ZwiftButtons.shiftUpRight);
    actions.result = const Success('', button: null);
    await press(ride, ZwiftButtons.a);
    expect(ble.writes, isEmpty);
  });

  test('follows the mapping, not the factory role of the button', () async {
    // `getKeyPair` finds the pair by button, so edit that one in place.
    final pair = actions.supportedApp!.keymap.getKeyPair(ZwiftButtons.shiftUpRight)!;
    final before = pair.inGameAction;
    addTearDown(() => pair.inGameAction = before);
    pair.inGameAction = InGameAction.uturn;
    await press(ride, ZwiftButtons.shiftUpRight);
    expect(ble.writes, isEmpty);
  });

  test('vibration off: nothing is sent', () async {
    await core.settings.setVibrationEnabled(false);
    await press(ride, ZwiftButtons.shiftUpRight);
    expect(ble.writes, isEmpty);
  });

  test('a stuck write does not hold up the press', () async {
    ble.block = Completer<void>();
    addTearDown(ble.block!.complete);
    await ride.performClick([ZwiftButtons.shiftUpRight]).timeout(const Duration(seconds: 1));
    expect(ble.writes, hasLength(1));
  });

  test('a hold sends one vibration for its one shift', () async {
    final pro = _connected(_ProRide(BleDevice(deviceId: 'pro', name: 'Zwift Ride')));
    await pro.performDown([ZwiftButtons.shiftUpRight]);
    await pumpEventQueue();
    await pro.performRelease([ZwiftButtons.shiftUpRight]);
    expect(ble.writes, hasLength(1));
  });

  test('Zwift Play uses its own wave on the pressed pod', () async {
    final play = _connected(
      ZwiftPlay(BleDevice(deviceId: 'play', name: 'Zwift Play'), deviceType: ZwiftDeviceType.playRight),
    );
    actions.supportedApp!.keymap
        .getOrCreateKeyPair(ZwiftButtons.sideButtonRight, trigger: ButtonTrigger.singleClick)
        .inGameAction = InGameAction.shiftUp;
    await press(play, ZwiftButtons.sideButtonRight);
    expect(ble.writes, [ZwiftHaptics.wave([0, 100, 100, 0])]);
  });

  test('a controller that cannot vibrate is sent nothing, held or tapped', () async {
    final click = _connected(ZwiftClickV2(BleDevice(deviceId: 'click', name: 'Zwift Click')));
    await press(click, ZwiftButtons.shiftUpRight);
    await click.performDown([ZwiftButtons.shiftUpRight]);
    await pumpEventQueue();
    expect(ble.writes, isEmpty);
  });
}
