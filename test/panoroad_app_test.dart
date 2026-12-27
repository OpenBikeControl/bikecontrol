// Panoroad as a trainer app: how it is reached, what it lists, and what the
// buttons of real controllers do in it by default.
import 'dart:io';

import 'package:bike_control/bluetooth/devices/elite/elite_square.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_click.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/pages/onboarding/steps/step_app.dart';
import 'package:bike_control/utils/keymap/apps/panoroad.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  Panoroad panoroad() => SupportedApp.supportedApps.whereType<Panoroad>().single;

  /// What [button] does on [trigger] by default, null when nothing.
  InGameAction? action(ControllerButton button, [ButtonTrigger trigger = ButtonTrigger.singleClick]) =>
      panoroad().keymap.getKeyPairs(button).where((kp) => kp.trigger == trigger).singleOrNull?.inGameAction;

  /// A pair's own text needs the settings; this one doesn't.
  String describe(KeyPair pair) => '${pair.buttons.map((b) => b.name).join('+')} on ${pair.trigger.name}';

  test('Panoroad is registered once, as an official supported app', () {
    final matches = SupportedApp.supportedApps.where((app) => app.name == 'Panoroad');
    expect(matches, hasLength(1));
    expect(matches.single.officialIntegration, isTrue);
  });

  test('Panoroad is reached via OpenBikeControl over the network only', () {
    final app = panoroad();
    expect(app.supportLevel(AppConnectionMethod.obpMdns), ConnectionSupport.supported);
    expect(app.supportLevel(AppConnectionMethod.obpBle), isNull);
    expect(app.connections, hasLength(1));
    expect(app.reachedOverBluetoothOnly, isFalse);
  });

  test('Panoroad draws its logo from code, needs no asset, and links to panoroad.cc', () {
    final app = panoroad();
    expect(app.logoAsset, isNull);
    expect(app.logoSvg, startsWith('<svg'));
    expect(app.hasLogo, isTrue);
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('panoroad')));
    expect(trainerAppGridLead(SupportedApp.supportedApps).first, isA<Panoroad>());
    expect(app.officialUrl, 'https://panoroad.cc');
  });

  test('the buttons Panoroad lists are known before it first connects', () {
    expect(
      panoroad().defaultObpSupportedButtons.map((b) => b.identifier).toList(),
      // dart format off
      [0x01, 0x02, 0x03, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x18, 0x19, 0x1A, 0x1C,
        0x33, 0x34, 0x37, 0x40, 0x44, 0x45],
      // dart format on
    );
  });

  test('Gear Set is the gear BikeControl reports, not an action to pick', () {
    expect(panoroad().ignoresObpAction(InGameAction.gearSet), isTrue);
    expect(panoroad().ignoresObpAction(InGameAction.shiftUp), isFalse);
  });

  group('default buttons', () {
    test('no default asks for something Panoroad does not list', () {
      final listed = panoroad().defaultObpSupportedButtons.map((b) => b.action).toSet();
      for (final pair in panoroad().keymap.keyPairs) {
        expect(pair.inGameAction, isNotNull, reason: describe(pair));
        expect(listed, contains(pair.inGameAction), reason: describe(pair));
        expect(panoroad().ignoresObpAction(pair.inGameAction!), isFalse, reason: describe(pair));
        expect(pair.physicalKey, isNull, reason: describe(pair));
      }
    });

    test('no button has two defaults on the same trigger', () {
      final seen = <(String, ButtonTrigger)>{};
      for (final pair in panoroad().keymap.keyPairs) {
        for (final button in pair.buttons) {
          expect(seen.add((button.name, pair.trigger)), isTrue, reason: '${button.name} on ${pair.trigger}');
        }
      }
    });

    test('actions that only work while held are on the hold', () {
      for (final pair in panoroad().keymap.keyPairs) {
        if (pair.inGameAction!.requiresHold) expect(pair.trigger, ButtonTrigger.longPress, reason: describe(pair));
      }
    });

    test('Zwift shifters shift: left down, right up', () {
      for (final b in [ZwiftButtons.shiftUpLeft, ZwiftButtons.shiftDownLeft, ZwiftButtons.sideButtonLeft]) {
        expect(action(b), InGameAction.shiftDown, reason: b.name);
      }
      for (final b in [ZwiftButtons.shiftUpRight, ZwiftButtons.shiftDownRight, ZwiftButtons.sideButtonRight]) {
        expect(action(b), InGameAction.shiftUp, reason: b.name);
      }
    });

    test('the left paddle looks around, both ways, and does nothing else', () {
      for (final b in [ZwiftButtons.paddleLeftInward, ZwiftButtons.paddleLeftOutward]) {
        expect(carriesLookAround(b), isTrue, reason: b.name);
        expect(panoroad().keymap.getKeyPairs(b).map((kp) => kp.inGameAction), [InGameAction.lookAround]);
      }
    });

    test('the right paddle brakes, both ways, while held, and does nothing else', () {
      for (final b in [ZwiftButtons.paddleRightInward, ZwiftButtons.paddleRightOutward]) {
        expect(panoroad().keymap.getKeyPairs(b).map((kp) => kp.inGameAction), [InGameAction.brake], reason: b.name);
        expect(action(b, ButtonTrigger.longPress), InGameAction.brake, reason: b.name);
      }
    });

    test('a Zwift Ride has both paddles; of two Zwift Play pods the left looks and the right brakes', () {
      InGameAction? only(ControllerButton b) => panoroad().keymap.getKeyPairs(b).single.inGameAction;
      final ride = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride'));
      final left = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'l'),
        deviceType: ZwiftDeviceType.playLeft,
      );
      final right = ZwiftPlay(
        BleDevice(name: 'Zwift Play', deviceId: 'r'),
        deviceType: ZwiftDeviceType.playRight,
      );
      Map<String, InGameAction?> paddles(dynamic controller) => {
        for (final ControllerButton b in controller.availableButtons)
          if (ZwiftPaddle.isPaddle(b)) b.name: only(b),
      };
      expect(paddles(ride), {
        'paddleLeftInward': InGameAction.lookAround,
        'paddleLeftOutward': InGameAction.lookAround,
        'paddleRightInward': InGameAction.brake,
        'paddleRightOutward': InGameAction.brake,
      });
      expect(paddles(left), {
        'paddleLeftInward': InGameAction.lookAround,
        'paddleLeftOutward': InGameAction.lookAround,
      });
      expect(paddles(right), {
        'paddleRightInward': InGameAction.brake,
        'paddleRightOutward': InGameAction.brake,
      });
    });

    test('Look Around is on nothing but the paddles', () {
      for (final pair in panoroad().keymap.keyPairs.where((kp) => kp.inGameAction == InGameAction.lookAround)) {
        expect(pair.buttons.every(carriesLookAround), isTrue, reason: describe(pair));
      }
    });

    test('the pad steers while held and moves through menus', () {
      expect(action(ZwiftButtons.navigationLeft, ButtonTrigger.longPress), InGameAction.steerLeft);
      expect(action(ZwiftButtons.navigationRight, ButtonTrigger.longPress), InGameAction.steerRight);
      // Nothing on the click: the hold then starts with the press, so a tap
      // is a short Steer Left, which Panoroad's menu reads as Left.
      expect(action(ZwiftButtons.navigationLeft), isNull);
      expect(action(ZwiftButtons.navigationRight), isNull);
      expect(action(ZwiftButtons.navigationUp), InGameAction.up);
      expect(action(ZwiftButtons.navigationDown), InGameAction.down);
    });

    test('A, B, Y, Z: select, back, menu, pause (hold: resume)', () {
      expect(action(ZwiftButtons.a), InGameAction.select);
      expect(action(ZwiftButtons.b), InGameAction.back);
      expect(action(ZwiftButtons.y), InGameAction.menu);
      expect(action(ZwiftButtons.z), InGameAction.pause);
      expect(action(ZwiftButtons.z, ButtonTrigger.longPress), InGameAction.resume);
    });

    test('U-turn, map, HUD and camera have a button', () {
      expect(action(ZwiftButtons.navigationDown, ButtonTrigger.longPress), InGameAction.uturn);
      expect(action(ZwiftButtons.powerUpLeft), InGameAction.uturn);
      expect(action(ZwiftButtons.onOffLeft), InGameAction.mapToggle);
      expect(action(ZwiftButtons.onOffRight), InGameAction.toggleUi);
      final camera = panoroad().keymap.getKeyPair(ZwiftButtons.powerUpRight)!;
      expect(camera.inGameAction, InGameAction.cameraAngle);
      expect(camera.inGameActionValue, isNotNull, reason: 'the editor needs a value for this action');
    });

    test('every button of a Zwift Ride, Play and Click has a default', () {
      final controllers = [
        ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'ride')),
        ZwiftPlay(
          BleDevice(name: 'Zwift Play', deviceId: 'l'),
          deviceType: ZwiftDeviceType.playLeft,
        ),
        ZwiftPlay(
          BleDevice(name: 'Zwift Play', deviceId: 'r'),
          deviceType: ZwiftDeviceType.playRight,
        ),
        ZwiftClick(BleDevice(name: 'Zwift Click', deviceId: 'click')),
      ];
      for (final controller in controllers) {
        for (final button in controller.availableButtons) {
          expect(
            panoroad().keymap.getKeyPairs(button),
            isNotEmpty,
            reason: '${controller.runtimeType}: ${button.name}',
          );
        }
      }
    });

    test('brake levers brake while held', () {
      for (final b in [
        EliteSquareButtons.leftBrake,
        EliteSquareButtons.rightBrake,
        WahooKickrShiftButtons.leftBrake,
        WahooKickrShiftButtons.rightBrake,
      ]) {
        expect(action(b, ButtonTrigger.longPress), InGameAction.brake, reason: b.name);
        expect(action(b), isNull, reason: b.name);
      }
    });

    test('KICKR BIKE steering buttons steer; Elite Square pad and face buttons follow the Zwift ones', () {
      expect(action(WahooKickrShiftButtons.leftSteer, ButtonTrigger.longPress), InGameAction.steerLeft);
      expect(action(WahooKickrShiftButtons.rightSteer, ButtonTrigger.longPress), InGameAction.steerRight);
      expect(action(EliteSquareButtons.up), InGameAction.up);
      expect(action(EliteSquareButtons.down), InGameAction.down);
      expect(action(EliteSquareButtons.a), InGameAction.select);
      expect(action(EliteSquareButtons.b), InGameAction.back);
      expect(action(EliteSquareButtons.y), InGameAction.menu);
      expect(action(EliteSquareButtons.z), InGameAction.pause);
    });
  });
}
