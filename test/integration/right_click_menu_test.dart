import 'dart:async';

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

import '../services/screen_actions/fake_screen.dart';
import 'harness/test_env.dart';

/// Notes the presses that did what the button is set to.
class _Actions extends BaseActions {
  _Actions() : super(supportedModes: const [SupportedMode.keyboard]);
  final List<String> normal = [];

  @override
  Future<ActionResult> performAction(
    ControllerButton button, {
    required bool isKeyDown,
    required bool isKeyUp,
    ButtonTrigger trigger = ButtonTrigger.singleClick,
  }) async {
    if (isKeyDown) normal.add(button.name);
    return Success('', button: button);
  }

  @override
  void cleanup() {}
}

/// Takes a while to look, as a real screen does.
class _SlowScreen extends FakeScreen {
  _SlowScreen(super.paint);
  Completer<void>? wait;

  @override
  Future<ScreenFrame> capture() async {
    await wait?.future;
    return super.capture();
  }
}

BleDevice _ble(String id) =>
    BleDevice(deviceId: id, name: 'Zwift Click', manufacturerDataList: const [], services: const []);

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late _Actions actions;
  late _SlowScreen screen;
  late ZwiftClickV2RightSide puck;

  const y = ZwiftButtons.y, z = ZwiftButtons.z, a = ZwiftButtons.a, b = ZwiftButtons.b;
  const plus = ZwiftButtons.shiftUpRight;
  // In a row: left, middle, right. One more below the middle.
  const left = Rect.fromLTWH(140, 120, 200, 130), middle = Rect.fromLTWH(380, 120, 200, 130);
  const right = Rect.fromLTWH(620, 120, 200, 130), below = Rect.fromLTWH(380, 330, 200, 130);

  ScreenFrame menu() {
    final p = Painting(background: const Color(0xFFF2F3F7));
    p.fill(const Rect.fromLTWH(0, 0, 70, 70), const Color(0xFF3B4350));
    for (final r in [left, middle, right, below]) {
      p.fill(r, const Color(0xFF445ACD));
    }
    return p.frame();
  }

  ScreenFrame ride() {
    final p = Painting();
    paintRide(p);
    return p.frame();
  }

  setUp(() async {
    await env.resetState();
    debugHostPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugHostPlatformOverride = null);
    final app = MyWhoosh();
    core.settings.setTrainerApp(app);
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    app.keymap.getOrCreateKeyPair(b, trigger: ButtonTrigger.singleClick).inGameAction = InGameAction.shiftDown;
    core.actionHandler = actions = _Actions()..supportedApp = app;
    screen = _SlowScreen(menu);
    core.screenActions = ScreenActions(screen, settle: Duration.zero, pageChange: Duration.zero)
      ..findElements = (frame) async => ElementFinder.find(frame);
    addTearDown(core.screenActions.dispose);
    core.connection.devices.clear();
    puck = ZwiftClickV2RightSide(_ble('aa:01'));
  });

  Future<void> down(ControllerButton button) async {
    await puck.handleButtonsClicked([button]);
    await pumpEventQueue();
  }

  Future<void> up() async {
    await puck.handleButtonsClicked([]);
    await pumpEventQueue();
  }

  Future<void> press(ControllerButton button) async {
    await down(button);
    await up();
  }

  bool frames(Rect rect) => screen.frame != null && (screen.frame!.center - rect.center * 2).distance < 8;

  test('the round buttons move the frame, and only that', () async {
    await press(y);
    expect(screen.frame, isNotNull);
    for (final (button, there) in [(y, middle), (z, left), (a, middle), (a, right), (z, middle), (b, below)]) {
      await press(button);
      expect(frames(there), isTrue, reason: '${button.name} ${screen.frame}');
    }
    expect(actions.normal, isEmpty);
    expect(screen.taps, isEmpty);
  });

  test('plus selects when let go, and goes back when held', () async {
    await press(y);
    await down(plus);
    expect(screen.taps, isEmpty);
    await up();
    expect(screen.taps, hasLength(1));
    expect(core.screenActions.menuActive, isTrue);

    await down(plus);
    // The puck repeats itself while held.
    await down(plus);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(screen.taps, hasLength(2));
    expect(screen.taps.last.dx, lessThan(140));
    await up();
    expect(screen.taps, hasLength(2));
    expect(actions.normal, isEmpty);
  });

  test('shifting does not open the menu frame, nor look at the screen', () async {
    await press(plus);
    await press(b);
    expect(actions.normal, ['shiftUpRight', 'b']);
    expect(screen.looks, 0);
    expect(screen.frame, isNull);
  });

  test('in a ride every button does what it is set to', () async {
    screen.paint = ride;
    await press(a);
    await press(y);
    await press(plus);
    expect(actions.normal, ['a', 'y', 'shiftUpRight']);
    expect(screen.looks, 1);
  });

  test('a press let go during the look still counts once', () async {
    screen
      ..paint = ride
      ..wait = Completer();
    unawaited(puck.handleButtonsClicked([a]));
    await puck.handleButtonsClicked([]);
    expect(actions.normal, isEmpty);
    screen.wait!.complete();
    await pumpEventQueue();
    expect(actions.normal, ['a']);
  });

  test('the first shift after the ride started goes through', () async {
    await press(y);
    screen.paint = ride;
    await press(plus);
    await press(plus);
    expect(actions.normal, ['shiftUpRight', 'shiftUpRight']);
    expect(screen.taps, isEmpty);
    expect(screen.frame, isNull);
  });

  test('shifts do not slip through while the next page comes in', () async {
    await press(y);
    await down(plus);
    screen.onTap = (_) => screen.wait = Completer();
    unawaited(puck.handleButtonsClicked([]));
    await pumpEventQueue();
    expect(core.screenActions.menuActive, isFalse);
    await press(b);
    expect(actions.normal, isEmpty);
    screen.wait!.complete();
    await pumpEventQueue();
    expect(core.screenActions.menuActive, isTrue);
  });

  test('with the left side connected, or without permission, nothing changes', () async {
    final leftSide = ZwiftClickV2LeftSide(_ble('aa:02'))..isConnected = true;
    core.connection.devices.add(leftSide);
    await press(a);
    core.connection.devices.clear();
    screen.failure = const ScreenException(ScreenProblem.noPermission);
    await press(a);
    expect(actions.normal, ['a', 'a']);
    expect(screen.frame, isNull);
  });
}
