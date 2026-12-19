// A Zwift paddle assigned to Look Around is read as travel, not as a press:
// what the Ride and the Play hand to the broadcaster, and what still presses.

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/emulation/profiles/zwift_profiles.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' hide RideButtonMask;
import 'package:universal_ble/universal_ble.dart';

import '../../../integration/harness/test_env.dart';

class _Sink implements LookAroundSink {
  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(_app([0x1C]));

  @override
  bool get canSendLookAround => true;

  final List<int> sent = [];

  @override
  Future<void> sendLookAround(int value) async => sent.add(value);
}

class _RecordingPeripheralServer extends PeripheralServer {
  final notified = <(String, Uint8List, String?)>[];

  @override
  Future<void> notify({required String characteristicId, required Uint8List value, String? deviceId}) async {
    notified.add((characteristicId, value, deviceId));
  }
}

Uint8List _appInfo(List<int> ids) => Uint8List.fromList([
  OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
  0x01,
  4,
  ...'game'.codeUnits,
  1,
  ...'1'.codeUnits,
  ids.length,
  ...ids,
]);

AppInfo _app(List<int> ids) => OpenBikeProtocolParser.parseAppInfo(_appInfo(ids));

KeyPair _pair(ControllerButton button, InGameAction action) =>
    KeyPair(buttons: [button], physicalKey: null, logicalKey: null, inGameAction: action);

/// The left paddle looks around, both ways; the right paddle presses.
List<KeyPair> _leftLooks() => [
  _pair(ZwiftButtons.paddleLeftOutward, InGameAction.lookAround),
  _pair(ZwiftButtons.paddleLeftInward, InGameAction.lookAround),
  _pair(ZwiftButtons.paddleRightOutward, InGameAction.shiftUp),
  _pair(ZwiftButtons.paddleRightInward, InGameAction.shiftDown),
  _pair(ZwiftButtons.a, InGameAction.select),
];

/// Every direction of both paddles looks around.
List<KeyPair> _bothLook() => [
  for (final b in [
    ZwiftButtons.paddleLeftOutward,
    ZwiftButtons.paddleLeftInward,
    ZwiftButtons.paddleRightOutward,
    ZwiftButtons.paddleRightInward,
  ])
    _pair(b, InGameAction.lookAround),
];

/// The minimum gap the broadcaster keeps between two messages, and some.
const _window = Duration(milliseconds: 50);

Future<void> main() async {
  final env = await IntegrationEnv.setUp();

  late StubActions actions;
  late ObcLookAroundBroadcaster previous;
  late ObcLookAroundBroadcaster broadcaster;
  late _Sink sink;
  late List<LookAroundSink> sinks;

  void useKeymap(List<KeyPair> keyPairs) {
    final app = CustomApp(profileName: 'look')..keymap.keyPairs = keyPairs;
    actions.supportedApp = app;
  }

  setUp(() async {
    await env.resetState();
    actions = StubActions();
    core.actionHandler = actions;
    useKeymap(_leftLooks());
    sink = _Sink();
    sinks = [sink];
    previous = core.obcLookAround;
    // No repeats: every value in `sent` is one the paddles asked for.
    broadcaster = ObcLookAroundBroadcaster(sinks: () => sinks, isAllowed: () => true, refreshInterval: null);
    core.obcLookAround = broadcaster;
  });

  tearDown(() {
    broadcaster.dispose();
    core.obcLookAround = previous;
  });

  group('Zwift Ride', () {
    late ZwiftRide ride;
    late List<ButtonNotification> presses;

    /// A keypad notification as the Ride sends it: [left] and [right] are the
    /// paddles' signed analog values, [buttonMap] has a 0 bit per held button.
    Future<void> notify({int? left, int? right, int buttonMap = 0xFFFFFFFF}) async {
      final status = RideKeyPadStatus(buttonMap: buttonMap);
      if (left != null) {
        status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.LEFT, analogValue: left));
      }
      if (right != null) {
        status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.RIGHT, analogValue: right));
      }
      await ride.processData(
        Uint8List.fromList([ZwiftConstants.RIDE_NOTIFICATION_MESSAGE_TYPE, ...status.writeToBuffer()]),
      );
      await Future<void>.delayed(_window);
    }

    setUp(() {
      ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
      presses = [];
      ride.actionStream.listen((n) {
        if (n is ButtonNotification) presses.add(n);
      });
    });

    test('one paddle tilted left looks left, by how far', () async {
      await notify(left: -50);
      expect(sink.sent, [0x80 - 63]);
      await notify(left: -100);
      expect(sink.sent.last, 0x02);
    });

    test('the same paddle tilted right looks right', () async {
      await notify(left: 50);
      expect(sink.sent, [0x80 + 63]);
      await notify(left: 100);
      expect(sink.sent.last, 0xFE);
    });

    test('travel below the press threshold already looks', () async {
      await notify(left: ZwiftRide.analogPaddleThreshold - 15);
      expect(sink.sent, [0x80 + 13], reason: '10 of 100 → round(12.6)');
    });

    test('the other paddle does not change the look, and keeps its press', () async {
      await notify(left: -50, right: 100);
      expect(sink.sent, [0x80 - 63]);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightOutward]);
      await notify(left: -50, right: -100);
      expect(sink.sent, [0x80 - 63]);
      await notify(right: -100);
      expect(sink.sent, [0x80 - 63, 0x80], reason: 'the left paddle is at rest');
    });

    test('a released paddle sends 0x80', () async {
      await notify(left: -100);
      await notify();
      expect(sink.sent, [0x02, 0x80]);
    });

    test('a paddle that looks around presses nothing', () async {
      await notify(left: -100);
      await notify(left: 100);
      await notify();
      expect(presses, isEmpty);
      expect(actions.performedActions, isEmpty);
    });

    test('a button held with the paddle still presses; the paddle is not in it', () async {
      // A bit at 0 is a held button.
      await notify(left: -100, buttonMap: 0xFFFFFFFF & ~RideButtonMask.A_BTN.mask);
      expect(presses.single.buttonsClicked, [ZwiftButtons.a]);
      expect(sink.sent, [0x02]);
    });

    test('with one direction assigned only that side looks; the other keeps its press and threshold', () async {
      useKeymap([
        _pair(ZwiftButtons.paddleLeftOutward, InGameAction.lookAround),
        _pair(ZwiftButtons.paddleLeftInward, InGameAction.shiftUp),
      ]);
      await notify(left: ZwiftRide.analogPaddleThreshold - 1); // inward, short of a press
      expect(presses, isEmpty);
      expect(sink.sent, [0x80], reason: 'not a look direction: straight ahead');
      await notify(left: 60);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleLeftInward]);
      expect(sink.sent, [0x80]);
      await notify(left: -60);
      expect(sink.sent.last, 0x80 - 76, reason: '0.6 × 126 = 75.6');
    });

    test('both paddles assigned: their travel adds up, within ±1', () async {
      useKeymap(_bothLook());
      await notify(left: -100, right: 100);
      expect(sink.sent, [0x80]);
      await notify(left: -20, right: 100);
      expect(sink.sent.last, 0x80 + 101, reason: '0.8 × 126 = 100.8');
      await notify(left: 60, right: 60);
      expect(sink.sent.last, 0xFE, reason: '1.2 stops at fully right');
      await notify(right: -100);
      expect(sink.sent.last, 0x02, reason: 'the right paddle tilted left looks left too');
      expect(presses, isEmpty);
    });

    test('paddles with another action behave as before and send no look', () async {
      useKeymap([
        _pair(ZwiftButtons.paddleLeftOutward, InGameAction.shiftDown),
        _pair(ZwiftButtons.paddleRightOutward, InGameAction.shiftUp),
      ]);
      await notify(left: -10);
      expect(presses, isEmpty);
      await notify(left: -60);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleLeftOutward]);
      expect(sink.sent, isEmpty);
    });

    test('reassigning the paddle away from Look Around ends the look with 0x00', () async {
      await notify(left: 100);
      expect(sink.sent, [0xFE]);
      useKeymap([_pair(ZwiftButtons.paddleLeftInward, InGameAction.shiftUp)]);
      await notify(left: 100);
      expect(sink.sent, [0xFE, 0x00]);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleLeftInward]);
    });

    test('disconnecting ends the look with 0x00', () async {
      await notify(left: 100);
      await ride.disconnect();
      await Future<void>.delayed(_window);
      expect(sink.sent, [0xFE, 0x00]);
    });
  });

  group('Zwift Play (one pod per side)', () {
    late ZwiftPlay left;
    late ZwiftPlay right;
    late List<ButtonNotification> presses;

    Future<void> notify(ZwiftPlay pod, int analogLR) async {
      await pod.processData(Uint8List.fromList(zwiftPlayNotification(rightPad: pod == right, analogLR: analogLR)));
      await Future<void>.delayed(_window);
    }

    setUp(() {
      left = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'l'),
        deviceType: ZwiftDeviceType.playLeft,
      );
      right = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'r'),
        deviceType: ZwiftDeviceType.playRight,
      );
      presses = [];
      for (final ZwiftDevice pod in [left, right]) {
        pod.actionStream.listen((n) {
          if (n is ButtonNotification) presses.add(n);
        });
      }
    });

    test('the left pod alone looks left and right', () async {
      await notify(left, -100);
      expect(sink.sent, [0x02]);
      await notify(left, 0);
      expect(sink.sent.last, 0x80);
      await notify(left, 100);
      expect(sink.sent.last, 0xFE);
      expect(presses, isEmpty);
    });

    test('partial travel looks, where a press needs the full tilt', () async {
      await notify(left, 40);
      expect(sink.sent, [0x80 + 50], reason: '0.4 × 126 = 50.4');
    });

    test('the right pod does not change the look, and keeps its press at a full tilt', () async {
      await notify(left, -100);
      await notify(right, 100);
      await notify(right, -60);
      expect(sink.sent, [0x02]);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightOutward]);
    });

    test('both pods assigned: they add up', () async {
      useKeymap(_bothLook());
      await notify(left, -100);
      await notify(right, 100);
      expect(sink.sent, [0x02, 0x80]);
      await notify(left, 0);
      expect(sink.sent.last, 0xFE);
    });

    test('a pod going away leaves the other one looking', () async {
      useKeymap(_bothLook());
      await notify(left, -100);
      await notify(right, 100);
      await left.disconnect();
      await Future<void>.delayed(_window);
      expect(sink.sent.last, 0xFE);
      await right.disconnect();
      await Future<void>.delayed(_window);
      expect(sink.sent.last, 0x00);
    });
  });

  group('over the OpenBikeControl BLE transport', () {
    late _RecordingPeripheralServer server;
    late OpenBikeControlBluetoothEmulator emulator;
    late ZwiftRide ride;

    List<List<int>> sent() => [
      for (final n in server.notified)
        if (n.$1 == OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID) n.$2.toList(),
    ];

    Future<void> pull({int? left, int? right}) async {
      final status = RideKeyPadStatus(buttonMap: 0xFFFFFFFF);
      if (left != null) {
        status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.LEFT, analogValue: left));
      }
      if (right != null) {
        status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.RIGHT, analogValue: right));
      }
      await ride.processData(
        Uint8List.fromList([ZwiftConstants.RIDE_NOTIFICATION_MESSAGE_TYPE, ...status.writeToBuffer()]),
      );
      await Future<void>.delayed(_window);
    }

    setUp(() {
      server = _RecordingPeripheralServer();
      emulator = OpenBikeControlBluetoothEmulator(server: server);
      sinks = [emulator];
      broadcaster.watchApps([emulator]);
      ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
    });

    test('an app listing 0x1C gets [0x01, 0x1C, value], and 0x80 on release', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([0x01, 0x02, 0x1C]));
      await pull(left: 100);
      await pull(left: -50);
      await pull();
      expect(sent(), [
        [0x01, 0x1C, 0xFE],
        [0x01, 0x1C, 0x80 - 63],
        [0x01, 0x1C, 0x80],
      ]);
      expect(server.notified.last.$3, 'central-1');
    });

    test('an app that does not list 0x1C gets nothing — no look, no press, no steering', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([0x01, 0x02, 0x18, 0x19, 0x1B]));
      await pull(left: 100);
      await pull(left: -100);
      await pull();
      expect(sent(), isEmpty);
    });

    test('an app that sent an empty list ("all buttons") did not ask for it either', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([]));
      await pull(left: 100);
      await pull();
      expect(sent(), isEmpty);
    });

    test('a press mapped to Look Around is not sent as a button', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([0x01, 0x02, 0x1C]));
      final result = await emulator.sendAction(
        _pair(ZwiftButtons.a, InGameAction.lookAround),
        isKeyDown: true,
        isKeyUp: false,
      );
      expect(result, isA<NotHandled>());
      expect(sent(), isEmpty);
    });
  });
}
