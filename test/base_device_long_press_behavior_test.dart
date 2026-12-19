import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> main() async {
  const testButton = ControllerButton('testButton');

  await AppLocalizations.load(Locale('en'));

  // Track devices to ensure cleanup across tests.
  final activeDevices = <BaseDevice>[];

  CustomApp buildApp({
    required bool hasSingle,
    required bool hasDouble,
    required bool hasLong,
  }) {
    final app = CustomApp(profileName: 'Test');
    if (hasSingle) {
      app.keymap.addKeyPair(
        KeyPair(
          buttons: [testButton],
          physicalKey: null,
          logicalKey: null,
          trigger: ButtonTrigger.singleClick,
          inGameAction: InGameAction.shiftUp,
        ),
      );
    }
    if (hasDouble) {
      app.keymap.addKeyPair(
        KeyPair(
          buttons: [testButton],
          physicalKey: null,
          logicalKey: null,
          trigger: ButtonTrigger.doubleClick,
          inGameAction: InGameAction.shiftDown,
        ),
      );
    }
    if (hasLong) {
      app.keymap.addKeyPair(
        KeyPair(
          buttons: [testButton],
          physicalKey: null,
          logicalKey: null,
          trigger: ButtonTrigger.longPress,
          inGameAction: InGameAction.steerLeft,
        ),
      );
    }
    return app;
  }

  setUp(() {
    core.actionHandler = StubActions();
  });

  tearDown(() async {
    // Disconnect all tracked devices to cancel any running timers.
    for (final device in activeDevices) {
      await device.disconnect();
    }
    activeDevices.clear();
  });

  test('fires long press immediately on button down when long press is the only mapped trigger', () async {
    final stubActions = core.actionHandler as StubActions;
    core.actionHandler.init(
      buildApp(
        hasSingle: false,
        hasDouble: false,
        hasLong: true,
      ),
    );
    final device = _TestDevice(button: testButton);
    activeDevices.add(device);

    await device.handleButtonsClicked([testButton]);

    expect(stubActions.performedActions.length, 1);
    expect(
      stubActions.performedActions.single,
      PerformedAction(testButton, isDown: true, isUp: false, trigger: ButtonTrigger.longPress),
    );

    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(stubActions.performedActions.length, 1);

    await device.handleButtonsClicked([]);
    expect(stubActions.performedActions.length, 2);
    expect(
      stubActions.performedActions.last,
      PerformedAction(testButton, isDown: false, isUp: true, trigger: ButtonTrigger.longPress),
    );
  });

  test('keeps delayed long press behavior when single click action is also mapped', () async {
    final stubActions = core.actionHandler as StubActions;
    core.actionHandler.init(
      buildApp(
        hasSingle: true,
        hasDouble: false,
        hasLong: true,
      ),
    );
    final device = _TestDevice(button: testButton);
    activeDevices.add(device);

    await device.handleButtonsClicked([testButton]);
    expect(stubActions.performedActions, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(stubActions.performedActions, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(stubActions.performedActions.length, 1);
    expect(
      stubActions.performedActions.single,
      PerformedAction(testButton, isDown: true, isUp: false, trigger: ButtonTrigger.longPress),
    );
  });

  test('letting go of a two-button press one button at a time fires nothing more', () async {
    // Stages and Di2 report every change of the held set, so a chord released
    // finger by finger arrives as [A, B] → [A] → []. The leftover [A] is the
    // tail of the chord, not a new press of A.
    const other = ControllerButton('otherButton');
    final stubActions = core.actionHandler as StubActions;
    final app = buildApp(hasSingle: true, hasDouble: false, hasLong: false);
    app.keymap.addKeyPair(
      KeyPair(
        buttons: [other],
        physicalKey: null,
        logicalKey: null,
        trigger: ButtonTrigger.singleClick,
        inGameAction: InGameAction.shiftDown,
      ),
    );
    core.actionHandler.init(app);
    final device = _ChordTestDevice(buttons: [testButton, other]);
    activeDevices.add(device);

    await device.handleButtonsClicked([testButton, other]);
    final afterChord = stubActions.performedActions.length;

    await device.handleButtonsClicked([testButton]);
    await device.handleButtonsClicked([]);
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(stubActions.performedActions.length, afterChord);

    // The next press of the button on its own is a normal press again.
    await device.handleButtonsClicked([testButton]);
    await device.handleButtonsClicked([]);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(stubActions.performedActions.length, greaterThan(afterChord));
  });

  group('implicit repeat on long press', () {
    test('starts repeating single click for Pro users with no explicit long press action', () async {
      final stubActions = core.actionHandler as StubActions;
      core.actionHandler.init(
        buildApp(
          hasSingle: true,
          hasDouble: false,
          hasLong: false,
        ),
      );
      final device = _ProTestDevice(button: testButton);
      activeDevices.add(device);

      // Press button
      await device.handleButtonsClicked([testButton]);

      // No immediate action — waiting for long press timer
      expect(stubActions.performedActions, isEmpty);

      // Wait for long press timer to fire (550ms)
      await Future<void>.delayed(const Duration(milliseconds: 600));

      // Should have started repeating single click
      expect(stubActions.performedActions, isNotEmpty);
      expect(
        stubActions.performedActions.first,
        PerformedAction(testButton, isDown: true, isUp: true, trigger: ButtonTrigger.singleClick),
      );

      // Wait for more repeats (150ms interval)
      final countAfterFirst = stubActions.performedActions.length;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(stubActions.performedActions.length, greaterThan(countAfterFirst));

      // All repeated actions should be single clicks
      for (final action in stubActions.performedActions) {
        expect(action.trigger, ButtonTrigger.singleClick);
        expect(action.isDown, true);
        expect(action.isUp, true);
      }

      // Release button to cancel repeat timer
      await device.handleButtonsClicked([]);
    });

    test('stops repeating on button release', () async {
      final stubActions = core.actionHandler as StubActions;
      core.actionHandler.init(
        buildApp(
          hasSingle: true,
          hasDouble: false,
          hasLong: false,
        ),
      );
      final device = _ProTestDevice(button: testButton);
      activeDevices.add(device);

      // Press and wait for repeat to start
      await device.handleButtonsClicked([testButton]);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(stubActions.performedActions, isNotEmpty);

      // Release button
      await device.handleButtonsClicked([]);

      // Allow any in-flight repeat callback to settle
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final countAfterRelease = stubActions.performedActions.length;

      // Wait and verify no more repeats fire
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(stubActions.performedActions.length, countAfterRelease);
    });

    test('stops repeating when the device disconnects mid-press', () async {
      // Regression: a Click with a flaky battery contact dropped its BLE link
      // between button-down and button-release. The release never arrived, so
      // the implicit repeat must be torn down by the drop path itself —
      // otherwise it keeps shifting until the link is re-established.
      final stubActions = core.actionHandler as StubActions;
      core.actionHandler.init(
        buildApp(
          hasSingle: true,
          hasDouble: false,
          hasLong: false,
        ),
      );
      final device = _ProTestDevice(button: testButton);
      activeDevices.add(device);
      device.isConnected = true;

      // Press and wait for the repeat to start, then let it fire again.
      await device.handleButtonsClicked([testButton]);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(stubActions.performedActions, isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(stubActions.performedActions.length, greaterThanOrEqualTo(2));

      // The link drops — no release ever arrives.
      await device.disconnect();
      expect(device.isConnected, isFalse);

      // Allow any in-flight repeat callback to settle.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final countAfterDrop = stubActions.performedActions.length;

      // Several repeat intervals later nothing else may have fired.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(stubActions.performedActions.length, countAfterDrop);

      // After reconnecting, a fresh press starts a new repeat.
      await device.connect();
      device.isConnected = true;
      await device.handleButtonsClicked([testButton]);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(stubActions.performedActions.length, greaterThan(countAfterDrop));
      expect(
        stubActions.performedActions.last,
        PerformedAction(testButton, isDown: true, isUp: true, trigger: ButtonTrigger.singleClick),
      );

      await device.handleButtonsClicked([]);
    });

    test('the log tells a repeating hold from a tap', () {
      fakeAsync((async) {
        core.actionHandler.init(buildApp(hasSingle: true, hasDouble: false, hasLong: false));
        final device = _ProTestDevice(button: testButton);
        activeDevices.add(device);
        final log = <String>[];
        device.actionStream.listen((n) {
          if (n is LogNotification) log.add(n.message);
        });

        device.handleButtonsClicked([testButton]);
        async.elapse(const Duration(milliseconds: 100));
        device.handleButtonsClicked([]);
        async.elapse(const Duration(seconds: 1));
        expect(log, ['Buttons released']);

        // 550 ms until the hold counts as one, then every 250 ms.
        device.handleButtonsClicked([testButton]);
        async.elapse(const Duration(milliseconds: 2100));
        device.handleButtonsClicked([]);
        async.elapse(const Duration(seconds: 1));
        expect(log.last, matches(RegExp(r'^Buttons released after [0-9.]+ s, fired 7 times$')));
      });
    });

    test('stops repeating on its own when the release never arrives', () {
      // Regression: a Zwift Ride's release got lost
      // while the link stayed up, and the repeat kept shifting down every
      // 250 ms for minutes — undoing every upshift — until the app was
      // restarted. A hold must not repeat forever on a lost release.
      fakeAsync((async) {
        final stubActions = core.actionHandler as StubActions;
        core.actionHandler.init(
          buildApp(
            hasSingle: true,
            hasDouble: false,
            hasLong: false,
          ),
        );
        final device = _ProTestDevice(button: testButton);
        activeDevices.add(device);

        device.handleButtonsClicked([testButton]);
        async.elapse(const Duration(seconds: 2));
        expect(stubActions.performedActions, isNotEmpty);

        // No release ever arrives.
        async.elapse(BaseDevice.maxRepeatDuration);
        final countAtLimit = stubActions.performedActions.length;

        async.elapse(const Duration(minutes: 1));
        expect(stubActions.performedActions.length, countAtLimit);

        // The release that finally arrives fires nothing extra, and the next
        // hold repeats again.
        device.handleButtonsClicked([]);
        async.flushMicrotasks();
        expect(stubActions.performedActions.length, countAtLimit);
        device.handleButtonsClicked([testButton]);
        async.elapse(const Duration(seconds: 1));
        expect(stubActions.performedActions.length, greaterThan(countAtLimit));
        device.handleButtonsClicked([]);
        async.flushMicrotasks();
      });
    });

    test('does not repeat for non-Pro users', () async {
      final stubActions = core.actionHandler as StubActions;
      core.actionHandler.init(
        buildApp(
          hasSingle: true,
          hasDouble: false,
          hasLong: false,
        ),
      );
      final device = _TestDevice(button: testButton); // non-Pro
      activeDevices.add(device);

      // Press button
      await device.handleButtonsClicked([testButton]);

      // Wait past long press timer — no repeat should start (no long press action for non-Pro)
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(stubActions.performedActions, isEmpty);

      // Release button — should fire single click normally
      await device.handleButtonsClicked([]);
      expect(stubActions.performedActions.length, 1);
      expect(
        stubActions.performedActions.single,
        PerformedAction(testButton, isDown: true, isUp: true, trigger: ButtonTrigger.singleClick),
      );
    });
  });
}

class _TestDevice extends BaseDevice {
  _TestDevice({required ControllerButton button})
    : super(
        'TestDevice',
        uniqueId: 'test-device-id',
        availableButtons: [button],
        icon: Icons.gamepad,
      );

  @override
  Future<void> connect() async {}
}

class _ProTestDevice extends BaseDevice {
  _ProTestDevice({required ControllerButton button})
    : super(
        'ProTestDevice',
        uniqueId: 'pro-test-device-id',
        availableButtons: [button],
        icon: Icons.gamepad,
      );

  @override
  bool get isProEnabledForRepeat => true;

  @override
  Future<void> connect() async {}
}

class _ChordTestDevice extends BaseDevice {
  _ChordTestDevice({required List<ControllerButton> buttons})
    : super(
        'ChordTestDevice',
        uniqueId: 'chord-test-device-id',
        availableButtons: buttons,
        icon: Icons.gamepad,
      );

  @override
  Future<void> connect() async {}
}
