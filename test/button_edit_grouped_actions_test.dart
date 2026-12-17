import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/actions/base_actions.dart' show StubActions;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/action_groups.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/widgets/keymap/action_group_title.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, PhysicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// The action picker lists a trainer app's actions by what they are for
/// (gears, trainer, navigate, …), not under the connection that carries them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'grouped-actions-test-anon-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  setUp(() async {
    debugHostPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.settings.setTrainerApp(TrainingPeaks());
    await core.settings.setLastTarget(Target.thisDevice);
    await core.settings.setObpMdnsEnabled(true);
    core.actionHandler.init(TrainingPeaks());
  });

  tearDown(() => debugHostPlatformOverride = null);

  Future<void> pumpEditor(
    WidgetTester tester, {
    Size size = const Size(400, 3000),
    KeyPair? keyPair,
    Locale locale = const Locale('en'),
  }) async {
    await AppLocalizations.load(locale);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        locale: locale,
        theme: ThemeData(colorScheme: ColorSchemes.darkZinc, radius: 0.7),
        home: Align(
          alignment: Alignment.topLeft,
          child: ButtonEditPage(
            device: ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'grouped-actions-ride')),
            keyPair: keyPair ?? KeyPair(buttons: [ZwiftButtons.a], physicalKey: null, logicalKey: null),
            keymap: TrainingPeaks().keymap,
            trigger: ButtonTrigger.singleClick,
            onUpdate: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Headwind uses the German action title and equal insets around its button', (tester) async {
    final fan = WahooKickrHeadwind(BleDevice(name: 'HEADWIND', deviceId: 'fan'));
    core.connection.devices.add(fan);
    addTearDown(() => core.connection.devices.remove(fan));
    await pumpEditor(
      tester,
      locale: const Locale('de'),
      keyPair: KeyPair(
        buttons: [ZwiftButtons.a],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.headwindSpeedCyclicInc,
      ),
    );
    final panel = find.byKey(const ValueKey(ActionDestination.accessory));
    final chip = find.descendant(of: panel, matching: find.byType(SelectableCard));
    final band = find.descendant(of: panel, matching: find.byType(ActionDestinationBand));
    final header = find.ancestor(of: band, matching: find.byType(BkTappable)).first;
    final label = AppLocalizations.current.actionHeadwindSpeedCyclicInc;
    expect(find.descendant(of: chip, matching: find.text(label)), findsOneWidget);
    expect(find.text('Headwind Speed Cyclic Increase'), findsNothing);
    final rect = tester.getRect(chip);
    // The top divider and bottom border each add one pixel.
    expect(rect.top - tester.getRect(header).bottom, closeTo(13, .1));
    expect(tester.getRect(panel).bottom - rect.bottom, closeTo(13, .1));
  });

  testWidgets('actions sit under intent groups, not under the connection', (tester) async {
    await pumpEditor(tester);
    final groups = tester.widgetList<ActionGroupTitle>(find.byType(ActionGroupTitle)).map((t) => t.group).toList();
    expect(groups, containsAllInOrder([ActionGroup.gears, ActionGroup.trainer, ActionGroup.navigate]));
    expect(find.text('Gears'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('OpenBikeControl actions'), findsNothing);
  });

  testWidgets('the trainer app\'s actions carry their translated names', (tester) async {
    await pumpEditor(tester);
    expect(find.text(InGameAction.shiftUp.title), findsOneWidget);
    expect(find.text('Left/Look Left'), findsNothing);
  });

  testWidgets('the head says what the click does now', (tester) async {
    await pumpEditor(
      tester,
      keyPair: KeyPair(
        buttons: [ZwiftButtons.a],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.shiftUp,
      ),
    );
    expect(find.textContaining('Now: '), findsOneWidget);
  });

  testWidgets('MyWhoosh\'s weak actions are marked, with one note per group, not one per card', (tester) async {
    core.settings.setTrainerApp(MyWhoosh());
    await core.settings.setObpBleEnabled(true);
    core.actionHandler.init(MyWhoosh());
    await pumpEditor(tester);
    final notes = find.text(AppLocalizations.current.markedActionsNotWellSupportedByMyWhoosh);
    expect(notes, findsWidgets);
    expect(
      notes.evaluate().length,
      lessThanOrEqualTo(tester.widgetList(find.byType(ActionGroupTitle)).length),
    );
    expect(find.text(AppLocalizations.current.notWellSupportedByMyWhoosh), findsNothing);
    // The mark has its own room next to the name.
    final card = find.ancestor(of: find.text(InGameAction.menu.title), matching: find.byType(SelectableCard));
    final mark = find.descendant(of: card, matching: find.byIcon(LucideIcons.triangleAlert));
    expect(
      tester.getRect(mark).overlaps(tester.getRect(find.text(InGameAction.menu.title))),
      isFalse,
    );
  });

  testWidgets('the head names the button the way a rider reads it, not its code name', (tester) async {
    await pumpEditor(
      tester,
      keyPair: KeyPair(buttons: [const ControllerButton('shiftDown')], physicalKey: null, logicalKey: null),
    );
    expect(find.text('Shift Down'), findsWidgets);
    expect(find.text('shiftDown'), findsNothing);
  });

  testWidgets('actions sit under the destination they go to, the trainer app before this device', (tester) async {
    await pumpEditor(tester);
    final bands = tester.widgetList<ActionDestinationBand>(find.byType(ActionDestinationBand)).toList();
    expect(bands.map((b) => b.destination), containsAllInOrder([ActionDestination.trainerApp, ActionDestination.thisDevice]));
    // The trainer app's band carries the app's name, prominently.
    expect(find.descendant(of: find.byType(ActionDestinationBand), matching: find.text('TrainingPeaks Virtual')), findsOneWidget);
    // Its intent groups follow its band, and come before this device's band.
    final appBand = tester.getTopLeft(find.byWidget(bands.firstWhere((b) => b.destination == ActionDestination.trainerApp))).dy;
    final deviceBand = tester.getTopLeft(find.byWidget(bands.firstWhere((b) => b.destination == ActionDestination.thisDevice))).dy;
    final navigate = tester.getTopLeft(find.text('Navigate')).dy;
    expect(navigate, greaterThan(appBand));
    expect(navigate, lessThan(deviceBand));
  });


  testWidgets('inside a destination the actions are chips as wide as their names', (tester) async {
    await pumpEditor(tester, size: const Size(390, 3000));
    final lap = find.ancestor(of: find.text(InGameAction.lap.title), matching: find.byType(SelectableCard));
    expect(tester.getSize(lap).width, lessThan(390 / 2 - 40));
    expect(find.descendant(of: lap, matching: find.byType(BkIconTile)), findsNothing);
  });

  testWidgets('the trainer app and the destination holding the current action are open; a closed one says what it holds', (tester) async {
    await pumpEditor(
      tester,
      keyPair: KeyPair(
        buttons: [ZwiftButtons.a],
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: LogicalKeyboardKey.keyA,
      ),
    );
    final panels = tester.widgetList<ActionDestinationPanel>(find.byType(ActionDestinationPanel)).toList();
    final open = {for (final p in panels) p.band.destination: p.initiallyExpanded};
    expect(open[ActionDestination.thisDevice], isTrue);
    expect(open[ActionDestination.trainerApp], isTrue);
    expect(find.text(InGameAction.lap.title), findsOneWidget);
    // Its head closes it, leaving the summary in place of its actions.
    await tester.tap(find.text('TrainingPeaks Virtual'));
    await tester.pump();
    expect(find.text(InGameAction.lap.title), findsNothing);
    expect(find.textContaining(' actions'), findsWidgets);
  });

  testWidgets('with nothing assigned the first destination opens', (tester) async {
    await pumpEditor(tester);
    final panels = tester.widgetList<ActionDestinationPanel>(find.byType(ActionDestinationPanel)).toList();
    expect(panels.first.initiallyExpanded, isTrue);
    expect(
      panels.skip(1).where((p) => p.band.destination != ActionDestination.trainerApp).every((p) => !p.initiallyExpanded),
      isTrue,
    );
  });

  testWidgets('a destination with three actions or fewer starts open', (tester) async {
    await pumpEditor(tester);
    for (final panel in tester.widgetList<ActionDestinationPanel>(find.byType(ActionDestinationPanel))) {
      final cards = find.descendant(of: find.byWidget(panel), matching: find.byType(SelectableCard));
      if (panel.initiallyExpanded) continue;
      // A closed panel holds more than three; its summary says how many.
      expect(cards, findsNothing);
      final count = int.parse(RegExp(r'(\d+) actions').firstMatch(panel.summary)!.group(1)!);
      expect(count, greaterThan(3), reason: '${panel.band.destination} is closed with $count actions');
    }
  });
}
