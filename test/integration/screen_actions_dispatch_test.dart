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
    await core.settings.setScreenActionsEnabled(true);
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

  Future<ActionResult> press(ControllerButton button) =>
      actions.performAction(button, isKeyDown: true, isKeyUp: false);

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

  test('switched off, or for another trainer app, the screen is never looked at', () async {
    await core.settings.setScreenActionsEnabled(false);
    await press(turn);
    await press(dpad);
    await core.settings.setScreenActionsEnabled(true);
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

  test('on Android the gesture consent comes first', () async {
    debugHostPlatformOverride = TargetPlatform.android;
    core.settings.setLocalEnabled(false);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    core.settings.setLocalEnabled(true);
    atJunction();
    expect((await press(turn)).message, AppLocalizations.current.accessibilityGesturesNeedConsent);
    expect(screen.looks, 0);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.full);
    expect(await press(turn), isA<Success>());
  });
}
