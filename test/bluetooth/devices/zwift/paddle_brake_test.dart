// A Zwift paddle assigned to Brake sends how far it is tilted as a braking
// strength to an app that takes one, and stays a press for every other app.

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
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
import 'package:bike_control/utils/keymap/apps/panoroad.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' hide RideButtonMask;
import 'package:universal_ble/universal_ble.dart';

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

KeyPair _pair(ControllerButton button, InGameAction action) => KeyPair(
  buttons: [button],
  physicalKey: null,
  logicalKey: null,
  inGameAction: action,
  isLongPress: action.requiresHold,
);

/// Panoroad's layout: the left paddle looks, the right paddle brakes.
List<KeyPair> _leftLooksRightBrakes() => [
  _pair(ZwiftButtons.paddleLeftOutward, InGameAction.lookAround),
  _pair(ZwiftButtons.paddleLeftInward, InGameAction.lookAround),
  _pair(ZwiftButtons.paddleRightOutward, InGameAction.brake),
  _pair(ZwiftButtons.paddleRightInward, InGameAction.brake),
  _pair(ZwiftButtons.a, InGameAction.select),
];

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
  late List<BrakeSink> brakeSinks;

  void useKeymap(List<KeyPair> keyPairs) {
    final app = CustomApp(profileName: 'brake')..keymap.keyPairs = keyPairs;
    actions.supportedApp = app;
  }

  setUp(() async {
    await env.resetState();
    actions = StubActions();
    core.actionHandler = actions;
    useKeymap(_leftLooksRightBrakes());
    brakeSink = _BrakeSink();
    lookSink = _LookSink();
    brakeSinks = [brakeSink];
    previousBrake = core.obcBrake;
    previousLook = core.obcLookAround;
    brake = ObcBrakeBroadcaster(sinks: () => brakeSinks, isAllowed: () => true);
    look = ObcLookAroundBroadcaster(sinks: () => [lookSink], isAllowed: () => true);
    core.obcBrake = brake;
    core.obcLookAround = look;
  });

  tearDown(() {
    brake.dispose();
    look.dispose();
    core.obcBrake = previousBrake;
    core.obcLookAround = previousLook;
  });

  Uint8List rideNotification({int? left, int? right, int buttonMap = 0xFFFFFFFF}) {
    final status = RideKeyPadStatus(buttonMap: buttonMap);
    if (left != null) {
      status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.LEFT, analogValue: left));
    }
    if (right != null) {
      status.analogPaddles.add(RideAnalogKeyPress(location: RideAnalogLocation.RIGHT, analogValue: right));
    }
    return Uint8List.fromList([ZwiftConstants.RIDE_NOTIFICATION_MESSAGE_TYPE, ...status.writeToBuffer()]);
  }

  group('Zwift Ride', () {
    late ZwiftRide ride;
    late List<ButtonNotification> presses;

    Future<void> notify({int? left, int? right, int buttonMap = 0xFFFFFFFF}) async {
      await ride.processData(rideNotification(left: left, right: right, buttonMap: buttonMap));
      await Future<void>.delayed(_window);
    }

    setUp(() {
      ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
      presses = [];
      ride.actionStream.listen((n) {
        if (n is ButtonNotification) presses.add(n);
      });
    });

    test('the right paddle brakes by how far it is tilted: percent + 1', () async {
      await notify(right: 50);
      expect(brakeSink.sent, [0x33]);
      await notify(right: 100);
      expect(brakeSink.sent.last, 0x65);
      await notify(right: 1);
      expect(brakeSink.sent.last, 0x02);
    });

    test('either direction brakes the same', () async {
      await notify(right: -50);
      expect(brakeSink.sent, [0x33]);
      await notify(right: 50);
      expect(brakeSink.sent, [0x33], reason: 'the same strength is not sent again');
      await notify(right: -100);
      expect(brakeSink.sent.last, 0x65);
    });

    test('travel below the press threshold already brakes', () async {
      await notify(right: ZwiftRide.analogPaddleThreshold - 15);
      expect(brakeSink.sent, [0x0B], reason: '10 %');
    });

    test('a released paddle sends 0x00', () async {
      await notify(right: 100);
      await notify();
      expect(brakeSink.sent, [0x65, 0x00]);
    });

    test('a paddle that brakes presses nothing and looks nowhere', () async {
      await notify(right: 100);
      await notify(right: -100);
      await notify();
      expect(presses, isEmpty);
      expect(actions.performedActions, isEmpty);
      expect(lookSink.sent, [0x80], reason: 'the look paddle is at rest');
    });

    test('the look paddle does not brake', () async {
      await notify(left: 100);
      await notify(left: -100);
      await notify();
      expect(brakeSink.sent, isEmpty);
      expect(lookSink.sent, [0xFE, 0x02, 0x80]);
    });

    test('looking and braking at once: each paddle its own value', () async {
      await notify(left: -50, right: 100);
      expect(lookSink.sent, [0x80 - 63]);
      expect(brakeSink.sent, [0x65]);
      await notify(left: -50);
      expect(lookSink.sent, [0x80 - 63]);
      expect(brakeSink.sent, [0x65, 0x00]);
      expect(presses, isEmpty);
    });

    test('a button held with the paddle still presses; the paddle is not in it', () async {
      await notify(right: 100, buttonMap: 0xFFFFFFFF & ~RideButtonMask.A_BTN.mask);
      expect(presses.single.buttonsClicked, [ZwiftButtons.a]);
      expect(brakeSink.sent, [0x65]);
    });

    test('both paddles on Brake: the harder pull counts', () async {
      useKeymap([
        for (final b in [
          ZwiftButtons.paddleLeftOutward,
          ZwiftButtons.paddleLeftInward,
          ZwiftButtons.paddleRightOutward,
          ZwiftButtons.paddleRightInward,
        ])
          _pair(b, InGameAction.brake),
      ]);
      await notify(left: 40, right: 80);
      expect(brakeSink.sent, [0x51]);
      await notify(left: -100, right: 80);
      expect(brakeSink.sent.last, 0x65);
    });

    test('with one direction on Brake only that direction brakes', () async {
      useKeymap([
        _pair(ZwiftButtons.paddleRightInward, InGameAction.brake),
        _pair(ZwiftButtons.paddleRightOutward, InGameAction.shiftUp),
      ]);
      await notify(right: -60); // inward
      expect(brakeSink.sent, [0x3D]);
      expect(presses, isEmpty);
      await notify(right: 60); // outward
      expect(brakeSink.sent, [0x3D, 0x00]);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightOutward]);
    });

    test('an app that does not take a strength keeps the press, with its threshold', () async {
      brakeSink.connectedApp.value = _app([0x01, 0x02, 0x1C]);
      await notify(right: ZwiftRide.analogPaddleThreshold - 1);
      expect(presses, isEmpty);
      await notify(right: 60);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightOutward]);
      await notify();
      expect(brakeSink.sent, isEmpty);
    });

    test('no app connected: Brake is a press', () async {
      brakeSinks = [];
      await notify(right: -100);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightInward]);
      expect(brakeSink.sent, isEmpty);
    });

    test('reassigning the paddle away from Brake releases it with 0x00', () async {
      await notify(right: 100);
      useKeymap([_pair(ZwiftButtons.paddleRightOutward, InGameAction.shiftUp)]);
      await notify(right: 100);
      expect(brakeSink.sent, [0x65, 0x00]);
      expect(presses.single.buttonsClicked, [ZwiftButtons.paddleRightOutward]);
    });

    test('disconnecting releases the brake with 0x00', () async {
      await notify(right: 100);
      await ride.disconnect();
      await Future<void>.delayed(_window);
      expect(brakeSink.sent, [0x65, 0x00]);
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

    test('the right pod brakes by its travel, either way, and releases with 0x00', () async {
      await notify(right, 40);
      expect(brakeSink.sent, [0x29]);
      await notify(right, -100);
      expect(brakeSink.sent.last, 0x65);
      await notify(right, 0);
      expect(brakeSink.sent, [0x29, 0x65, 0x00]);
      expect(presses, isEmpty);
      expect(lookSink.sent, isEmpty, reason: 'the right pod has no look paddle');
    });

    test('the left pod looks and does not brake', () async {
      await notify(left, -100);
      await notify(left, 100);
      await notify(left, 0);
      expect(lookSink.sent, [0x02, 0xFE, 0x80]);
      expect(brakeSink.sent, isEmpty);
      expect(presses, isEmpty);
    });

    test('the right pod going away releases the brake; the left pod keeps looking', () async {
      await notify(left, -100);
      await notify(right, 100);
      await right.disconnect();
      await Future<void>.delayed(_window);
      expect(brakeSink.sent, [0x65, 0x00]);
      expect(lookSink.sent, [0x02]);
    });
  });

  group('Panoroad defaults', () {
    setUp(() {
      actions.supportedApp = SupportedApp.supportedApps.whereType<Panoroad>().single;
    });

    test('Zwift Ride: the left paddle looks both ways, the right paddle brakes both ways', () async {
      final ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
      Future<void> notify({int? left, int? right}) async {
        await ride.processData(rideNotification(left: left, right: right));
        await Future<void>.delayed(_window);
      }

      await notify(left: -100);
      await notify(left: 100);
      await notify(right: 100);
      await notify(right: -50);
      await notify();
      expect(lookSink.sent, [0x02, 0xFE, 0x80]);
      expect(brakeSink.sent, [0x65, 0x33, 0x00]);
    });

    test('Zwift Play: the left pod looks both ways, the right pod brakes both ways', () async {
      final left = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'l'),
        deviceType: ZwiftDeviceType.playLeft,
      );
      final right = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'r'),
        deviceType: ZwiftDeviceType.playRight,
      );
      Future<void> notify(ZwiftPlay pod, int analogLR) async {
        await pod.processData(Uint8List.fromList(zwiftPlayNotification(rightPad: pod == right, analogLR: analogLR)));
        await Future<void>.delayed(_window);
      }

      await notify(left, -100);
      await notify(left, 100);
      await notify(left, 0);
      await notify(right, 100);
      await notify(right, -50);
      await notify(right, 0);
      expect(lookSink.sent, [0x02, 0xFE, 0x80]);
      expect(brakeSink.sent, [0x65, 0x33, 0x00]);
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
      await ride.processData(rideNotification(left: left, right: right));
      await Future<void>.delayed(_window);
    }

    setUp(() {
      server = _RecordingPeripheralServer();
      emulator = OpenBikeControlBluetoothEmulator(server: server);
      brakeSinks = [emulator];
      brake.watchApps([emulator]);
      ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
    });

    test('an app listing 0x1A gets [0x01, 0x1A, strength], and 0x00 on release', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([0x01, 0x02, 0x1A, 0x1C]));
      await pull(right: 100);
      await pull(right: -25);
      await pull();
      expect(sent(), [
        [0x01, 0x1A, 0x65],
        [0x01, 0x1A, 0x1A],
        [0x01, 0x1A, 0x00],
      ]);
      expect(server.notified.last.$3, 'central-1');
    });

    test('an app that does not list 0x1A gets no strength', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([0x01, 0x02, 0x1C]));
      await pull(right: 100);
      await pull();
      expect(sent(), isEmpty);
    });

    test('an app that sent an empty list ("all buttons") gets no strength either', () async {
      emulator.onAppInfoWrite('central-1', _appInfo([]));
      await pull(right: 10);
      await pull();
      expect(sent(), isEmpty);
    });
  });
}
