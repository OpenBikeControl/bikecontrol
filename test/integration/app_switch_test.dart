import 'package:bike_control/bluetooth/devices/gyroscope/gyroscope_steering.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/app_switcher.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keypress_simulator_platform_interface/keypress_simulator_platform_interface.dart';

import '../services/screen_actions/fake_screen.dart';
import 'harness/test_env.dart';

class _TestActions extends BaseActions {
  _TestActions() : super(supportedModes: const [SupportedMode.keyboard]);
  @override
  void cleanup() {}
}

class _Computer extends KeyPressSimulatorPlatform {
  String front = 'target';
  String? problem;
  final pressed = <PhysicalKeyboardKey>[];
  final held = <PhysicalKeyboardKey>{};

  @override
  Future<({String name, bool isTarget})> switchApp(List<String> apps) async {
    if (problem case final code?) throw PlatformException(code: code);
    expect(apps, contains('MyWhoosh'));
    front = front == 'target' ? 'other' : 'target';
    return (name: front == 'target' ? 'MyWhoosh' : 'Browser', isTarget: front == 'target');
  }

  @override
  Future<String> frontApp(List<String> apps) async => front;

  @override
  Future<void> simulateKeyPressInFront({
    required PhysicalKeyboardKey key,
    // ignore: deprecated_member_use
    List<ModifierKey> modifiers = const [],
    bool keyDown = true,
  }) async {
    if (keyDown) {
      pressed.add(key);
      held.add(key);
    } else {
      held.remove(key);
    }
  }
}

Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  late _TestActions actions;
  late _Computer computer;
  late MyWhoosh app;

  const toggle = ControllerButton('switchButton');
  const up = ControllerButton('dpadUp', action: InGameAction.up);
  const select = ControllerButton('aButton', action: InGameAction.select);
  const back = ControllerButton('bButton', action: InGameAction.back);
  const space = ControllerButton('spaceButton');
  const shift = ControllerButton('shiftButton', action: InGameAction.shiftUp);
  const ownShift = ControllerButton('ownShiftButton');

  setUp(() async {
    await env.resetState();
    debugHostPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugHostPlatformOverride = null);
    IAPManager.instance.setProForTesting(enabled: true);
    addTearDown(() => IAPManager.instance.setProForTesting(enabled: false));
    app = MyWhoosh();
    core.settings.setTrainerApp(app);
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    app.keymap.keyPairs.addAll([
      KeyPair(buttons: const [toggle], physicalKey: null, logicalKey: null, inGameAction: InGameAction.switchApp),
      KeyPair(buttons: const [space], physicalKey: PhysicalKeyboardKey.space, logicalKey: LogicalKeyboardKey.space),
      // Picked by hand in the button editor, which leaves no ride action.
      KeyPair(buttons: const [ownShift], physicalKey: PhysicalKeyboardKey.keyI, logicalKey: LogicalKeyboardKey.keyI),
      KeyPair(
        buttons: const [shift],
        physicalKey: PhysicalKeyboardKey.keyK,
        logicalKey: LogicalKeyboardKey.keyK,
        inGameAction: InGameAction.shiftUp,
      ),
    ]);
    actions = _TestActions()..supportedApp = app;
    core.actionHandler = actions;
    final before = KeyPressSimulatorPlatform.instance;
    computer = _Computer();
    KeyPressSimulatorPlatform.instance = computer;
    addTearDown(() => KeyPressSimulatorPlatform.instance = before);
    core.appSwitcher = AppSwitcher();
    core.screenActions = ScreenActions(
      FakeScreen(() => Painting().frame())..failure = const ScreenException(ScreenProblem.appNotVisible),
    );
  });

  Future<ActionResult> press(ControllerButton button) async {
    final result = await actions.performAction(button, isKeyDown: true, isKeyUp: false);
    await actions.performAction(button, isKeyDown: false, isKeyUp: true);
    return result;
  }

  test('a press switches away, the next one back', () async {
    final away = await press(toggle);
    expect(away, isA<Success>());
    expect(away.message, AppLocalizations.current.switchedToApp('Browser'));
    expect(core.appSwitcher.away, isTrue);

    expect((await press(toggle)).message, AppLocalizations.current.switchedToApp('MyWhoosh'));
    expect(core.appSwitcher.away, isFalse);
  });

  test('navigation buttons work the other app, each press once', () async {
    await press(toggle);
    for (final button in [up, select, back, space]) {
      expect(await press(button), isA<Success>(), reason: button.name);
    }
    expect(computer.pressed, [
      PhysicalKeyboardKey.arrowUp,
      PhysicalKeyboardKey.enter,
      PhysicalKeyboardKey.escape,
      PhysicalKeyboardKey.space,
    ]);
    expect(computer.held, isEmpty);
  });

  test('without switching, nothing goes to the app in front', () async {
    computer.front = 'other';
    await press(up);
    await press(space);
    expect(computer.pressed, isEmpty);
  });

  test('shifting and steering stay with the ride', () async {
    await press(toggle);
    await press(shift);
    await press(ownShift);
    await press(GyroscopeSteeringButtons.values.first);
    expect(computer.pressed, isEmpty);
  });

  test('going back with the mouse ends it', () async {
    await press(toggle);
    computer.front = 'target';
    await press(up);
    computer.front = 'other';
    await press(up);
    expect(computer.pressed, isEmpty);
  });

  test('says what is missing', () async {
    final l = AppLocalizations.current;
    for (final (code, message) in [
      ('notRunning', l.switchAppNotRunning('MyWhoosh')),
      ('noOtherApp', l.switchAppNoOtherApp('MyWhoosh')),
    ]) {
      computer.problem = code;
      final result = await press(toggle);
      expect(result, isA<Error>());
      expect(result.message, message);
    }
    expect(core.appSwitcher.away, isFalse);
  });
}
