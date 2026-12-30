import 'package:bike_control/bluetooth/devices/gyroscope/gyroscope_steering.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:bike_control/services/screen_actions/junction_finder.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/my_whoosh_emotes.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/utils/settings/settings.dart' show AccessibilityDisclosure;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/screen_actions/fake_screen.dart';
import 'harness/test_env.dart';

class _TestActions extends BaseActions {
  _TestActions() : super(supportedModes: const [SupportedMode.keyboard]);
  @override
  void cleanup() {}
}

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late _TestActions actions;
  late FakeScreen screen;
  late MyWhoosh app;

  const turn = ControllerButton('turnButton');
  const dpad = ControllerButton('dpadDown', action: InGameAction.down);

  setUp(() async {
    await env.resetState();
    debugHostPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugHostPlatformOverride = null);
    // Part of Base.
    IAPManager.instance.setProForTesting(enabled: false);
    app = MyWhoosh();
    core.settings.setTrainerApp(app);
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    app.keymap.keyPairs.add(
      KeyPair(buttons: const [turn], physicalKey: null, logicalKey: null, inGameAction: InGameAction.junctionNext),
    );
    actions = _TestActions()..supportedApp = app;
    core.actionHandler = actions;
    screen = FakeScreen(() {
      final p = Painting();
      paintRide(p);
      return p.frame();
    });
    core.screenActions = ScreenActions(screen, settle: Duration.zero, pageChange: Duration.zero)
      ..findElements = (frame) async => ElementFinder.find(frame);
    addTearDown(core.screenActions.dispose);
  });

  Future<ActionResult> press(ControllerButton button) => actions.performAction(button, isKeyDown: true, isKeyUp: false);

  void atJunction() => screen.paint = () {
    final p = Painting();
    paintRide(p);
    paintTile(p, JunctionDirection.left, const Offset(418, 408), chosen: screen.taps.isEmpty);
    paintTile(p, JunctionDirection.right, const Offset(542, 408), chosen: screen.taps.isNotEmpty);
    return p.frame();
  };

  test('a mapped button takes the junction', () async {
    atJunction();
    expect(await press(turn), isA<Success>());
    expect(screen.taps, hasLength(1));
  });

  test('letting go of it does nothing', () async {
    atJunction();
    expect(await actions.performAction(turn, isKeyDown: false, isKeyUp: true), isA<Ignored>());
    expect(screen.looks, 0);
  });

  test('without a junction it says so and taps nothing', () async {
    final result = await press(turn);
    expect(result, isA<Error>());
    expect(result.message, AppLocalizations.current.screenActionsNoJunction);
    expect(screen.taps, isEmpty);
  });

  test('a missing permission and a hidden app are named', () async {
    final l = AppLocalizations.current;
    for (final (problem, message) in [
      (ScreenProblem.noPermission, l.screenActionsNoPermission),
      (ScreenProblem.appNotVisible, l.screenActionsAppNotVisible),
    ]) {
      screen.failure = ScreenException(problem);
      expect((await press(turn)).message, message);
    }
  });

  test('an emote is picked on the screen on Android, and has a key elsewhere', () async {
    const smile = ControllerButton('smileButton');
    app.keymap.keyPairs.add(
      KeyPair(
        buttons: const [smile],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.emote,
        inGameActionValue: 7,
      ),
    );
    var open = false;
    screen
      ..paint = (() {
        final p = Painting();
        paintRide(p);
        paintEmotes(p, open: open);
        return p.frame();
      })
      ..onTap = ((_) => open = !open);
    await press(smile);
    expect(screen.looks, 0);

    debugHostPlatformOverride = TargetPlatform.android;
    await core.settings.setScreenActionsConsent(true);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.full);
    final result = await press(smile);
    expect(result, isA<Success>());
    expect(result.message, MyWhooshEmote.thumbsUp.label);
    expect(screen.taps, hasLength(2));
  });

  test('switched off, or for another trainer app, the screen is never looked at', () async {
    core.settings.setLocalEnabled(false);
    await press(turn);
    await press(dpad);
    core.settings.setLocalEnabled(true);
    core.settings.setTrainerApp(Zwift());
    await press(turn);
    expect(screen.looks, 0);
  });

  test('a D-pad moves the menu frame without being mapped', () async {
    app.keymap.keyPairs.removeWhere((k) => k.buttons.contains(dpad));
    screen.paint = () {
      final p = Painting(background: const Color(0xFFF2F3F7));
      p.fill(const Rect.fromLTWH(340, 200, 200, 150), const Color(0xFF445ACD));
      return p.frame();
    };
    expect(await press(dpad), isA<Success>());
    expect(screen.frame, isNotNull);
  });

  test('Y opens the menu of a ride on the screen, which it never did over the network', () async {
    app.keymap.keyPairs.add(
      KeyPair(
        buttons: const [ZwiftButtons.y],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.menu,
      ),
    );
    screen.onTap = (point) {
      if (point.dx < 200 && point.dy > 1100) {
        screen.paint = () {
          final p = Painting(background: const Color(0xFFF2F3F7));
          p.fill(const Rect.fromLTWH(340, 200, 200, 150), const Color(0xFF445ACD));
          return p.frame();
        };
      }
    };
    final result = await press(ZwiftButtons.y);
    expect(result, isA<Success>(), reason: result.message);
    expect(screen.taps, hasLength(1));
    expect(core.screenActions.menuActive, isTrue);
  });

  group('the default left and right of a Zwift controller', () {
    const left = ZwiftButtons.navigationLeft, right = ZwiftButtons.navigationRight;
    Future<ActionResult> hold(ControllerButton b) =>
        actions.performAction(b, isKeyDown: true, isKeyUp: false, trigger: ButtonTrigger.longPress);
    Future<ActionResult> release(ControllerButton b) =>
        actions.performAction(b, isKeyDown: false, isKeyUp: true, trigger: ButtonTrigger.longPress);

    void menu() => screen.paint = () {
      final p = Painting(background: const Color(0xFFF2F3F7));
      p.fill(const Rect.fromLTWH(140, 200, 200, 150), const Color(0xFF445ACD));
      p.fill(const Rect.fromLTWH(600, 200, 200, 150), const Color(0xFF445ACD));
      return p.frame();
    };

    test('brings up the menu frame, then moves it', () async {
      menu();
      await hold(left);
      await pumpEventQueue();
      expect(screen.frame, isNotNull);
      // The release of a press that steered goes the same way.
      expect(await release(left), isNot(isA<Ignored>()));
      await hold(right);
      await release(right);
      final onRight = screen.frame!;
      await hold(left);
      expect(await release(left), isA<Ignored>());
      expect(screen.frame!.left, lessThan(onRight.left));
      await hold(right);
      expect(screen.frame, onRight);
    });

    test('steers in a ride, and looks only once', () async {
      for (var i = 0; i < 3; i++) {
        await hold(left);
        await pumpEventQueue();
        await release(left);
      }
      expect(screen.frame, isNull);
      expect(screen.looks, 1);
    });

    test('steering by phone never looks', () async {
      menu();
      app.keymap.keyPairs.add(
        KeyPair(
          buttons: [GyroscopeSteeringButtons.values.first],
          physicalKey: null,
          logicalKey: null,
          inGameAction: InGameAction.steerLeft,
          trigger: ButtonTrigger.longPress,
        ),
      );
      await hold(GyroscopeSteeringButtons.values.first);
      await pumpEventQueue();
      expect(screen.looks, 0);
    });
  });

  test('on Android the gesture consent comes first', () async {
    debugHostPlatformOverride = TargetPlatform.android;
    core.settings.setLocalEnabled(false);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    core.settings.setLocalEnabled(true);
    await core.settings.setScreenActionsConsent(true);
    atJunction();
    expect((await press(turn)).message, AppLocalizations.current.accessibilityGesturesNeedConsent);
    expect(screen.looks, 0);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.full);
    expect(await press(turn), isA<Success>());
  });
}
