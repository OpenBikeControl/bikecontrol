import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart' show ButtonTrigger;
import 'package:bike_control/widgets/keymap_explanation.dart' show SplitByUppercase;
import 'package:flutter_test/flutter_test.dart';

import 'harness/test_env.dart';

/// Real [BaseActions.performAction] — only [cleanup] is stubbed, so the
/// keymap → pro-guard → connection-routing logic under test runs for real.
class _RealChainActions extends BaseActions {
  _RealChainActions() : super(supportedModes: const [SupportedMode.keyboard, SupportedMode.touch]);

  @override
  void cleanup() {}
}

/// Regression for issue #367: when the trainer app (Zwift) has disconnected,
/// pressing a virtual-shifting button reported the misleading
/// "Could not perform <key>: No action assigned" instead of saying the trainer
/// app is not connected.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();

  late _RealChainActions actions;

  setUp(() async {
    // A Zwift mDNS connection is enabled (so a connection method exists) but
    // nothing is connected to it — exactly the "Zwift was closed" state.
    await env.resetState(prefs: {
      'trainer_app': 'Zwift',
      'zwift_mdns_emulator_enabled': true,
    });
    actions = _RealChainActions()..supportedApp = Zwift();
    core.actionHandler = actions;
  });

  tearDown(() async {
    await env.resetConnection();
  });

  Future<ActionResult> press(ControllerButton button) =>
      actions.performAction(button, isKeyDown: true, isKeyUp: true);

  test('a virtual-shifting press with no connected trainer names the trainer app', () async {
    final result = await press(ZwiftButtons.shiftUpRight);

    expect(result, isA<Error>());
    expect((result as Error).type, ErrorType.trainerAppNotConnected);
    // The real reason — not the misleading "No action assigned".
    expect(result.message, contains('Zwift'));
    expect(result.message, contains('not connected'));
    expect(result.message, isNot(contains('No action assigned')));
  });

  test('still fires when local control is enabled (the exact #367 trigger)', () async {
    // Local keyboard control makes isTrainerConnected() true, which previously
    // let the press slip through to the "no action assigned" keyboard fallback.
    await env.resetState(prefs: {
      'trainer_app': 'Zwift',
      'zwift_mdns_emulator_enabled': true,
      'local_control_enabled': true,
    });
    actions = _RealChainActions()..supportedApp = Zwift();
    core.actionHandler = actions;

    final result = await press(ZwiftButtons.shiftUpRight);

    expect(result, isA<Error>());
    expect((result as Error).type, ErrorType.trainerAppNotConnected);
    expect(result.message, isNot(contains('No action assigned')));
  });

  test('with only keyboard control, an action without a key points to the network method', () async {
    // The rider's only connection method is Local (keyboard). Zwift has no
    // keyboard shortcut for the Ride On Bomb, so Z can't be sent at all —
    // that's not "Zwift does not support it", it needs a network connection.
    await env.resetState(prefs: {
      'trainer_app': 'Zwift',
      'last_target': 'thisDevice',
      'local_control_enabled': true,
    });
    actions = _RealChainActions()..supportedApp = Zwift();
    core.actionHandler = actions;

    final result = await actions.performAction(
      ZwiftButtons.z,
      isKeyDown: true,
      isKeyUp: true,
      trigger: ButtonTrigger.longPress,
    );

    expect(result, isA<Error>());
    expect((result as Error).type, ErrorType.trainerNotConnected);
    expect(
      result.message,
      AppLocalizations.current.trainerAppNoKeyboardCommandForAction(
        InGameAction.rideOnBomb.title,
        'Zwift',
        AppLocalizations.current.connectDirectlyOverNetwork,
      ),
    );
  });

  test('with keyboard control and a network method that is not connected, it says not connected', () async {
    // The network method is set up, it just isn't connected right now:
    // pointing the rider to it would be wrong.
    await env.resetState(prefs: {
      'trainer_app': 'Zwift',
      'last_target': 'thisDevice',
      'local_control_enabled': true,
      'zwift_mdns_emulator_enabled': true,
    });
    actions = _RealChainActions()..supportedApp = Zwift();
    core.actionHandler = actions;

    final result = await actions.performAction(
      ZwiftButtons.z,
      isKeyDown: true,
      isKeyUp: true,
      trigger: ButtonTrigger.longPress,
    );

    expect(result, isA<Error>());
    expect((result as Error).type, ErrorType.trainerAppNotConnected);
    expect(
      result.message,
      AppLocalizations.current.trainerAppNotConnectedForButton(ZwiftButtons.z.name.splitByUpperCase(), 'Zwift'),
    );
  });

  test('with only keyboard control, an app without a network method is not sent there', () async {
    await env.resetState(prefs: {
      'trainer_app': 'TrainingPeaks Virtual',
      'last_target': 'thisDevice',
      'local_control_enabled': true,
    });
    final app = CustomApp(profileName: 'TP');
    app.setKey(ZwiftButtons.z, physicalKey: null, logicalKey: null, inGameAction: InGameAction.rideOnBomb);
    actions = _RealChainActions()..supportedApp = app;
    core.actionHandler = actions;

    final result = await press(ZwiftButtons.z);

    expect(result, isA<Error>());
    expect(
      result.message,
      AppLocalizations.current.trainerAppNoKeyboardCommand(InGameAction.rideOnBomb.title, 'TrainingPeaks Virtual'),
    );
  });

  test('localized message matches the new ARB string', () async {
    final result = await press(ZwiftButtons.shiftUpRight);

    expect(
      result.message,
      AppLocalizations.current.trainerAppNotConnectedForButton(
        ZwiftButtons.shiftUpRight.name.splitByUpperCase(),
        'Zwift',
      ),
    );
  });
}
