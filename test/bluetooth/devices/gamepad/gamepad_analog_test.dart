// A gamepad stick or trigger assigned to Look Around or Brake sends how far it
// is moved, like a Zwift paddle, and presses nothing.

import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../integration/harness/test_env.dart';

class _BrakeSink implements BrakeSink {
  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(_app([0x1A, 0x1C]));

  @override
  bool get canSendBrake => true;

  final List<int> sent = [];

  @override
  Future<void> sendBrake(int value) async => sent.add(value);
}

class _LookSink implements LookAroundSink {
  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(_app([0x1A, 0x1C]));

  @override
  bool get canSendLookAround => true;

  final List<int> sent = [];

  @override
  Future<void> sendLookAround(int value) async => sent.add(value);
}

AppInfo _app(List<int> ids) => OpenBikeProtocolParser.parseAppInfo(
  Uint8List.fromList([
    OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
    0x01,
    4,
    ...'game'.codeUnits,
    1,
    ...'1'.codeUnits,
    ids.length,
    ...ids,
  ]),
);

KeyPair _pair(String button, InGameAction action) => KeyPair(
  buttons: [ControllerButton(button, sourceDeviceId: 'pad')],
  physicalKey: null,
  logicalKey: null,
  inGameAction: action,
  isLongPress: action.requiresHold,
);

/// The minimum gap the broadcasters keep between two messages, and some.
const _window = Duration(milliseconds: 50);

Future<void> main() async {
  final env = await IntegrationEnv.setUp();

  late StubActions actions;
  late ObcBrakeBroadcaster previousBrake;
  late ObcLookAroundBroadcaster previousLook;
  late ObcBrakeBroadcaster brake;
  late ObcLookAroundBroadcaster look;
  late _BrakeSink brakeSink;
  late _LookSink lookSink;
  late GamepadDevice pad;
  late List<ButtonNotification> presses;

  void useKeymap(List<KeyPair> keyPairs) {
    actions.supportedApp = CustomApp(profileName: 'pad')..keymap.keyPairs = keyPairs;
  }

  Future<void> move(String axis, double value) async {
    pad.debugAxis(axis, value);
    await Future<void>.delayed(_window);
  }

  setUp(() async {
    await env.resetState();
    actions = StubActions();
    core.actionHandler = actions;
    // The left stick looks, the right trigger brakes, the right stick shifts.
    useKeymap([
      _pair('leftStickX_-1', InGameAction.lookAround),
      _pair('leftStickX_1', InGameAction.lookAround),
      _pair('rightTrigger_1', InGameAction.brake),
      _pair('rightStickY_1', InGameAction.shiftUp),
    ]);
    brakeSink = _BrakeSink();
    lookSink = _LookSink();
    previousBrake = core.obcBrake;
    previousLook = core.obcLookAround;
    brake = ObcBrakeBroadcaster(sinks: () => [brakeSink], isAllowed: () => true);
    look = ObcLookAroundBroadcaster(sinks: () => [lookSink], isAllowed: () => true);
    core.obcBrake = brake;
    core.obcLookAround = look;
    pad = GamepadDevice('Pad', id: 'pad');
    presses = [];
    pad.actionStream.listen((n) {
      if (n is ButtonNotification && n.buttonsClicked.isNotEmpty) presses.add(n);
    });
  });

  tearDown(() {
    brake.dispose();
    look.dispose();
    core.obcBrake = previousBrake;
    core.obcLookAround = previousLook;
  });

  test('sticks and triggers carry Look Around, plain buttons do not', () {
    expect(carriesLookAround(const ControllerButton('leftStickX_-1')), isTrue);
    expect(carriesLookAround(const ControllerButton('rightTrigger_1')), isTrue);
    expect(carriesLookAround(const ControllerButton('a')), isFalse);
    expect(carriesLookAround(const ControllerButton('leftStickX')), isFalse);
    expect(carriesLookAround(const ControllerButton('dpadLeft_1')), isFalse);
  });

  test('the stick looks by how far it is moved, both ways, and presses nothing', () async {
    await move('leftStickX', 1.0);
    expect(lookSink.sent.last, 0xFE);
    await move('leftStickX', -1.0);
    expect(lookSink.sent.last, 0x02);
    await move('leftStickX', 0.5);
    expect(lookSink.sent.last, 0x80 + 63);
    await move('leftStickX', 0.0);
    expect(lookSink.sent.last, 0x80);
    expect(presses, isEmpty);
    expect(actions.performedActions, isEmpty);
  });

  test('a stick drifting inside the dead zone looks straight ahead', () async {
    await move('leftStickX', 0.05);
    expect(lookSink.sent, [0x80]);
  });

  test('the trigger brakes by how far it is pulled', () async {
    await move('rightTrigger', 0.5);
    expect(brakeSink.sent, [0x33]);
    await move('rightTrigger', 1.0);
    expect(brakeSink.sent.last, 0x65);
    await move('rightTrigger', 0.0);
    expect(brakeSink.sent.last, 0x00);
    expect(presses, isEmpty);
  });

  test('an app that does not take a strength keeps the trigger a press', () async {
    brakeSink.connectedApp.value = _app([0x01, 0x02, 0x1C]);
    await move('rightTrigger', 0.4);
    expect(presses, isEmpty, reason: 'a light pull is no press');
    await move('rightTrigger', 1.0);
    expect(presses.single.buttonsClicked.single.name, 'rightTrigger_1');
    expect(brakeSink.sent, isEmpty);
  });

  test('a stick on another action still presses at full travel', () async {
    await move('rightStickY', 1.0);
    expect(presses.single.buttonsClicked.single.name, 'rightStickY_1');
    expect(lookSink.sent, isEmpty);
    expect(brakeSink.sent, isEmpty);
  });

  test('with one direction on Look Around, the other direction still presses', () async {
    useKeymap([
      _pair('leftStickX_1', InGameAction.lookAround),
      _pair('leftStickX_-1', InGameAction.shiftDown),
    ]);
    await move('leftStickX', 1.0);
    expect(lookSink.sent.last, 0xFE);
    expect(presses, isEmpty);
    await move('leftStickX', -1.0);
    expect(lookSink.sent.last, 0x80, reason: 'the pressing side looks nowhere');
    expect(presses.single.buttonsClicked.single.name, 'leftStickX_-1');
  });

  test('disconnecting stops looking and braking', () async {
    await move('leftStickX', 1.0);
    await move('rightTrigger', 1.0);
    await pad.disconnect();
    await Future<void>.delayed(_window);
    expect(lookSink.sent.last, 0x00);
    expect(brakeSink.sent.last, 0x00);
  });
}
