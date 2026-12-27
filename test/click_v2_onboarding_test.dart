import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/click_v2_onboarding.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickV2LeftSide _leftSide() => ZwiftClickV2LeftSide(
  BleDevice(deviceId: 'left-1', name: 'Zwift Click', manufacturerDataList: const [], services: const []),
);

ZwiftClickV2RightSide _rightSide() => ZwiftClickV2RightSide(
  BleDevice(deviceId: 'right-1', name: 'Zwift Click', manufacturerDataList: const [], services: const []),
);

ZwiftClickV2 _unified() => ZwiftClickV2(
  BleDevice(deviceId: 'click-1', name: 'Zwift Click', manufacturerDataList: const [], services: const []),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Click V2 onboarding setting', () {
    late Settings settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings();
      settings.prefs = await SharedPreferences.getInstance();
    });

    test('defaults to not done', () {
      expect(settings.getClickV2OnboardingDone(), isFalse);
    });

    test('round-trips', () async {
      await settings.setClickV2OnboardingDone(true);
      expect(settings.getClickV2OnboardingDone(), isTrue);

      await settings.setClickV2OnboardingDone(false);
      expect(settings.getClickV2OnboardingDone(), isFalse);
    });

    test('reports done when prefs were never initialised', () {
      // Device detection can run before Settings.init (e.g. in unit tests).
      // Reporting "done" keeps an uninitialised Settings from ever gating a
      // connection, and must not throw on the late `prefs` field.
      expect(Settings().getClickV2OnboardingDone(), isTrue);
    });

    test('exposes whether prefs are initialised', () {
      expect(settings.isInitialized, isTrue);
      expect(Settings().isInitialized, isFalse);
    });
  });

  group('ClickV2Onboarding.isPending', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.settings.prefs = await SharedPreferences.getInstance();
      screenshotMode = false;
    });

    tearDown(() {
      screenshotMode = false;
    });

    test('pending for a fresh install', () {
      expect(ClickV2Onboarding.isPending, isTrue);
    });

    test('not pending once completed', () async {
      await core.settings.setClickV2OnboardingDone(true);
      expect(ClickV2Onboarding.isPending, isFalse);
    });

    test('not pending for riders who already chose unlock-with-Zwift', () async {
      // unlock_mode defaults to false, so true can only be a deliberate past
      // choice — those riders are treated as already onboarded.
      await core.settings.setUnlockWithZwift(true);
      expect(ClickV2Onboarding.isPending, isFalse);
    });

    test('still pending for riders on the default restart mode', () async {
      await core.settings.setUnlockWithZwift(false);
      expect(ClickV2Onboarding.isPending, isTrue);
    });

    test('not pending when Zwift or Rouvy unlocks the controller', () async {
      // Rouvy reaches the controller through BikeControl's controller endpoint.
      await core.settings.setZwiftMdnsEmulatorEnabled(true);
      for (final app in [Zwift(), Rouvy()]) {
        core.settings.setTrainerApp(app);
        expect(ClickV2Onboarding.isPending, isFalse, reason: app.name);
        expect(ClickV2Onboarding.unlocksWithZwift, isTrue, reason: app.name);
        // The app unlocks it: no "locked / unlock now" for the rider.
        expect(_leftSide().requiresZwiftUnlock, isFalse, reason: app.name);
        expect(_leftSide().setupNeed, isNull, reason: app.name);
        expect(_rightSide().shouldAutoConnect, isTrue, reason: app.name);
      }
    });

    // Rouvy answers the left puck's unlock challenge only over BikeControl's
    // controller endpoint ("Direct connection via the network"). With only the
    // Local method on, nothing ever answers it: the left puck stayed locked
    // and silent while BikeControl showed it connected (support chat 8fd2f690).
    test('Rouvy without the network controller endpoint does not unlock it', () async {
      core.settings.setTrainerApp(Rouvy());
      await core.settings.setZwiftMdnsEmulatorEnabled(false);
      expect(ClickV2Onboarding.isPending, isTrue);
      expect(ClickV2Onboarding.unlocksWithZwift, isFalse);

      await core.settings.setZwiftMdnsEmulatorEnabled(true);
      expect(ClickV2Onboarding.isPending, isFalse);
      expect(ClickV2Onboarding.unlocksWithZwift, isTrue);
    });

    test('still pending with an app that does not unlock it', () {
      core.settings.setTrainerApp(CustomApp());
      expect(ClickV2Onboarding.isPending, isTrue);
      expect(ClickV2Onboarding.unlocksWithZwift, isFalse);
    });

    test('a right-side-only choice survives Zwift', () async {
      await core.settings.setClickV2OnboardingDone(true);
      await core.settings.setClickV2RightSideOnly(true);
      core.settings.setTrainerApp(Zwift());
      expect(ClickV2Onboarding.unlocksWithZwift, isFalse);
    });

    test('never pending in screenshot mode', () {
      screenshotMode = true;
      expect(ClickV2Onboarding.isPending, isFalse);
    });

    // The onboarding video films the explainer: it keeps screenshotMode for
    // the machine state it pins but opts back in to the real auto-prompt.
    test('pending in screenshot mode when the video capture opts in', () {
      screenshotMode = true;
      debugClickV2OnboardingInScreenshotMode = true;
      addTearDown(() => debugClickV2OnboardingInScreenshotMode = false);
      expect(ClickV2Onboarding.isPending, isTrue);
    });

    test('the opt-in changes nothing outside screenshot mode', () async {
      debugClickV2OnboardingInScreenshotMode = true;
      addTearDown(() => debugClickV2OnboardingInScreenshotMode = false);
      await core.settings.setClickV2OnboardingDone(true);
      expect(ClickV2Onboarding.isPending, isFalse);
    });
  });

  group('Click V2 names in screenshot mode', () {
    tearDown(() {
      screenshotMode = false;
      debugKeepsControllerNamesInScreenshotMode = false;
    });

    test('store screenshots anonymise the controller', () {
      screenshotMode = true;
      expect(_unified().toString(), 'Controller');
    });

    // The onboarding video shows the rider's real controller by name.
    test('the video capture keeps the real name', () {
      screenshotMode = true;
      debugKeepsControllerNamesInScreenshotMode = true;
      expect(_unified().toString(), ZwiftClickV2.label);
    });
  });

  group('right-side-only setting', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.settings.prefs = await SharedPreferences.getInstance();
    });

    test('defaults to off and round-trips', () async {
      expect(core.settings.getClickV2RightSideOnly(), isFalse);

      await core.settings.setClickV2RightSideOnly(true);
      expect(core.settings.getClickV2RightSideOnly(), isTrue);

      await core.settings.setClickV2RightSideOnly(false);
      expect(core.settings.getClickV2RightSideOnly(), isFalse);
    });

    test('reads false when prefs were never initialised', () {
      // Both connect gates read this during device detection, which can run
      // before Settings.init. It must not throw on the late `prefs` field, and
      // "off" is the answer that changes no existing behaviour.
      expect(Settings().getClickV2RightSideOnly(), isFalse);
    });
  });

  // The right side's gate is what the mode setting actually drives: it must
  // connect in the left-side restart mode too. Which
  // pucks are *present* in right-side-only mode is a separate mechanism — the
  // ignored list — covered in the gate integration test.
  group('connect gates per unlock mode', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.settings.prefs = await SharedPreferences.getInstance();
      await core.settings.setClickV2OnboardingDone(true);
      screenshotMode = false;
    });

    test('right-side-only: the right side connects', () async {
      await core.settings.setClickV2RightSideOnly(true);
      await core.settings.setUnlockWithZwift(false);

      // The left side is normally kept away by the ignored list — see the
      // ignore/un-ignore group below.
      expect(_rightSide().shouldAutoConnect, isTrue);
    });

    // Backstop for a left puck that slipped past the ignored list: connecting
    // it would run the left-side restart loop next to the working right side,
    // rebooting the puck every few seconds.
    test('right-side-only: a left side that is not ignored stays disconnected', () async {
      await core.settings.setClickV2RightSideOnly(true);
      await core.settings.setUnlockWithZwift(false);

      expect(_leftSide().shouldAutoConnect, isFalse);
    });

    test('unlock-with-Zwift: both sides connect', () async {
      await core.settings.setClickV2RightSideOnly(false);
      await core.settings.setUnlockWithZwift(true);

      expect(_rightSide().shouldAutoConnect, isTrue);
      expect(_leftSide().shouldAutoConnect, isTrue);
    });

    // The right handshake no longer cancels the left puck's reset timer, so
    // both pucks run together in this mode.
    test('left-side restart mode: both sides connect', () async {
      await core.settings.setClickV2RightSideOnly(false);
      await core.settings.setUnlockWithZwift(false);

      expect(_rightSide().shouldAutoConnect, isTrue);
      expect(_leftSide().shouldAutoConnect, isTrue);
    });

    test('nothing connects while the mode is still unchosen', () async {
      await core.settings.setClickV2OnboardingDone(false);

      expect(ClickV2Onboarding.isPending, isTrue);
      expect(_rightSide().shouldAutoConnect, isFalse);
      expect(_leftSide().shouldAutoConnect, isFalse);
    });

  });

  group('chooseRightSideOnly keymap', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.settings.prefs = await SharedPreferences.getInstance();
      core.actionHandler = StubActions();
    });

    // One puck has to cover both directions. Zwift's built-in map binds the
    // right paddle to shiftUp and the *left* paddle to shiftDown, so without
    // this remap the rider could only ever shift up.
    test('leaves the right puck able to shift both ways', () async {
      core.actionHandler.supportedApp = Zwift();

      await ClickV2Onboarding.chooseRightSideOnly();

      final app = core.actionHandler.supportedApp;
      expect(app, isA<CustomApp>());
      expect(app!.keymap.getKeyPair(ZwiftButtons.shiftUpRight, trigger: ButtonTrigger.singleClick)?.inGameAction,
          InGameAction.shiftUp);
      expect(app.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick)?.inGameAction,
          InGameAction.shiftDown);
    });

    // The remap is a convenience layered on the mode; the mode is the thing
    // the rider actually chose. A keymap that can't be written (no trainer app
    // picked yet) must not leave the choice half-applied.
    test('still applies the mode when no trainer app is selected', () async {
      core.actionHandler.supportedApp = null;

      await ClickV2Onboarding.chooseRightSideOnly();

      expect(core.settings.getClickV2RightSideOnly(), isTrue);
      expect(core.settings.getUnlockWithZwift(), isFalse);
      expect(core.settings.getClickV2OnboardingDone(), isTrue);
    });
  });
}
