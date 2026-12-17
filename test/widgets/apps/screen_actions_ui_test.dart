import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, screenshotMode;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/utils/actions/base_actions.dart' show StubActions, SupportedMode;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/widgets/apps/local_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../services/screen_actions/fake_screen.dart';
import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();
  late FakeScreen screen;

  setUp(() async {
    screenshotMode = false;
    debugHostPlatformOverride = TargetPlatform.macOS;
    core.settings.setTrainerApp(MyWhoosh());
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    core.actionHandler = StubActions(supportedModes: const [SupportedMode.keyboard])..init(MyWhoosh());
    screen = FakeScreen(() => Painting().frame());
    core.screenActions = ScreenActions(screen);
  });

  tearDown(() async {
    screenshotMode = true;
    debugHostPlatformOverride = null;
    await core.settings.reset();
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(420, 5000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: Scaffold(child: child),
      ),
    );
    await tester.pump();
  }

  Finder title() => find.text(AppLocalizations.current.screenActionsTitle);

  testWidgets('the switch turns on-screen buttons on and off', (tester) async {
    await pump(tester, SingleChildScrollView(child: LocalTile(small: false)));
    await tester.tap(title());
    await tester.pumpAndSettle();
    expect(core.settings.getScreenActionsEnabled(), isTrue);
    await tester.tap(title());
    await tester.pumpAndSettle();
    expect(core.settings.getScreenActionsEnabled(), isFalse);
  });

  testWidgets('Android asks for consent first', (tester) async {
    debugHostPlatformOverride = TargetPlatform.android;
    await pump(tester, SingleChildScrollView(child: LocalTile(small: false)));
    await tester.tap(title());
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppLocalizations.current.deny));
    await tester.pumpAndSettle();
    expect(core.settings.getScreenActionsEnabled(), isFalse);
    await tester.tap(title());
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppLocalizations.current.allow));
    await tester.pumpAndSettle();
    expect(core.settings.getScreenActionsEnabled(), isTrue);
  });

  testWidgets('not offered for other apps or where the system cannot do it', (tester) async {
    core.settings.setTrainerApp(Zwift());
    await pump(tester, SingleChildScrollView(child: LocalTile(small: false)));
    expect(title(), findsNothing);
    core.settings.setTrainerApp(MyWhoosh());
    debugHostPlatformOverride = TargetPlatform.linux;
    expect(core.logic.showScreenActions, isFalse);
    for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
      debugHostPlatformOverride = platform;
      expect(core.logic.showScreenActions, isTrue, reason: platform.name);
    }
    screen.supported = false;
    await core.screenActions.checkSupport();
    expect(core.logic.showScreenActions, isFalse);
  });

  testWidgets('a button can be set to switch apps', (tester) async {
    IAPManager.instance.setProForTesting(enabled: true);
    addTearDown(() => IAPManager.instance.setProForTesting(enabled: false));
    final pair = KeyPair(buttons: [ControllerButton('KEYCODE_VOLUME_UP')], physicalKey: null, logicalKey: null);
    await pump(
      tester,
      ButtonEditPage(
        device: HidDevice('C10'),
        keyPair: pair,
        keymap: MyWhoosh().keymap,
        trigger: ButtonTrigger.singleClick,
        onUpdate: () {},
      ),
    );
    await tester.tap(find.text(AppLocalizations.current.actionDestinationDevice));
    await tester.pumpAndSettle();
    await tester.tap(find.text(InGameAction.switchApp.title));
    await tester.pumpAndSettle();
    expect(pair.inGameAction, InGameAction.switchApp);
    expect(pair.hasActiveAction, isTrue);
    expect(pair.waitsForConnectionMethod, isFalse);
    expect(pair.label, InGameAction.switchApp.title);
    for (final (platform, offered) in [
      (TargetPlatform.windows, true),
      (TargetPlatform.android, false),
      (TargetPlatform.linux, false),
    ]) {
      debugHostPlatformOverride = platform;
      expect(core.logic.showAppSwitch, offered, reason: platform.name);
    }
  });

  testWidgets('a button can step through the menus without any other connection', (tester) async {
    await core.settings.setScreenActionsEnabled(true);
    final pair = KeyPair(buttons: [ControllerButton('KEYCODE_VOLUME_UP')], physicalKey: null, logicalKey: null);
    final page = ButtonEditPage(
      device: HidDevice('C10'),
      keyPair: pair,
      keymap: MyWhoosh().keymap,
      trigger: ButtonTrigger.singleClick,
      onUpdate: () {},
    );
    await pump(tester, page);
    for (final action in ScreenActions.offeredMenuActions) {
      expect(find.text(action.title), findsOneWidget, reason: action.name);
    }
    final l = AppLocalizations.current;
    expect(find.textContaining(l.screenActionsMenuHint(l.actionUp, l.actionDown, l.actionSelect)), findsOneWidget);
    expect(find.textContaining(l.screenActionsDpadHint), findsOneWidget);
    // Moves the frame only, but is a set button all the same.
    await tester.tap(find.text(InGameAction.navigateLeft.title));
    await tester.pumpAndSettle();
    expect(pair.inGameAction, InGameAction.navigateLeft);
    expect(pair.hasActiveAction, isTrue);
    expect(pair.waitsForConnectionMethod, isFalse);
  });

  testWidgets('a button can be set to a junction', (tester) async {
    await core.settings.setScreenActionsEnabled(true);
    final pair = KeyPair(buttons: [ControllerButton('KEYCODE_VOLUME_UP')], physicalKey: null, logicalKey: null);
    await pump(
      tester,
      ButtonEditPage(
        device: HidDevice('C10'),
        keyPair: pair,
        keymap: MyWhoosh().keymap,
        trigger: ButtonTrigger.singleClick,
        onUpdate: () {},
      ),
    );
    // Each one is its own card, with MyWhoosh's actions above this device's.
    final thisDevice = tester.getTopLeft(find.text(AppLocalizations.current.actionDestinationDevice)).dy;
    for (final action in ScreenActions.rideActions) {
      expect(find.text(action.title), findsOneWidget, reason: action.name);
      expect(tester.getTopLeft(find.text(action.title)).dy, lessThan(thisDevice));
    }
    await tester.tap(find.text(InGameAction.junctionNext.title));
    await tester.pumpAndSettle();
    expect(pair.inGameAction, InGameAction.junctionNext);
    expect(pair.hasActiveAction, isTrue);
    expect(pair.label, InGameAction.junctionNext.title);
    expect(pair.waitsForConnectionMethod, isFalse);
    await core.settings.setScreenActionsEnabled(false);
    expect(pair.waitsForConnectionMethod, isTrue);
  });
}
