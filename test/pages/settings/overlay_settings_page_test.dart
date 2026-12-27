// Settings → Overlay: the overlay's own page, reached from the row that
// already existed (it used to push the trainer page and scroll it). A live
// preview of the pill sits on top and follows the field switches below it.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/pages/proxy_device_details/real_bike_preset_sheet.dart';
import 'package:bike_control/pages/settings/overlay_settings_page.dart';
import 'package:bike_control/pages/settings/settings_page.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/overlay/trainer_overlay_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../helpers/fake_overlay_controller.dart';
import '../../helpers/live_trainer.dart';
import '../../widget_snapshot.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(430, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ShadcnApp(
      localizationsDelegates: [
        ...ShadcnLocalizations.localizationsDelegates,
        const OtherLocalizationsDelegate(),
        AppLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      theme: BkTheme.build(Brightness.dark),
      home: home,
    ),
  );
  await tester.pump();
}

Finder _switchFor(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(Row)).first,
  matching: find.byType(Switch),
);

Future<void> main() async {
  await ensureSnapshotHarness();
  late AppLocalizations l;
  late FakeOverlayController overlay;

  setUp(() async {
    l = AppLocalizations.current;
    core.settings.setTrainerApp(MyWhoosh());
    overlay = FakeOverlayController();
    TrainerOverlayService.setForTest(overlay);
    TrainerOverlayService.debugSupportedPlatform = true;
    await core.settings.setOverlayFields({OverlayField.gearRatio, OverlayField.controls});
  });

  tearDown(() {
    TrainerOverlayService.resetForTest();
    TrainerOverlayService.debugSupportedPlatform = null;
    core.connection.devices.clear();
  });

  testWidgets('the Settings row opens the Overlay page', (tester) async {
    attachLiveTrainer();
    await _pump(
      tester,
      const Scaffold(
        child: SingleChildScrollView(padding: EdgeInsets.symmetric(horizontal: 12), child: SettingsPage()),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('settings-overlay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(OverlaySettingsPage), findsOneWidget);
  });

  testWidgets('the preview sits on top and follows the field switches, power and cadence included', (tester) async {
    final (:proxy, :definition) = attachLiveTrainer();
    await _pump(tester, OverlaySettingsPage(device: proxy, definition: definition));

    final preview = find.byKey(const ValueKey('overlay-preview'));
    expect(preview, findsOneWidget);
    expect(find.descendant(of: preview, matching: find.byType(TrainerOverlayView)), findsOneWidget);
    expect(
      tester.getBottomLeft(preview).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text(l.overlayEnabled)).dy),
      reason: 'the preview heads the page',
    );
    // The live gear; watts and rpm only when their fields are on (off here).
    expect(find.descendant(of: preview, matching: find.text('${definition.currentGear.value}')), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.textContaining('rpm')), findsNothing);

    // The fields are only offered while the overlay is on.
    expect(find.text(l.overlayFieldGearRatio), findsNothing);
    await tester.tap(_switchFor(l.overlayEnabled));
    await tester.pump();
    await tester.pump();
    expect(overlay.shows, 1);
    expect(find.text(l.overlayFieldGearRatio), findsOneWidget);
    expect(find.text(l.overlayFieldPower), findsOneWidget);
    expect(find.text(l.overlayFieldCadence), findsOneWidget);

    // Power and cadence are optional fields, and the preview follows them.
    Finder rpm() => find.descendant(of: preview, matching: find.textContaining('rpm'));
    Finder watts() => find.descendant(of: preview, matching: find.textContaining(' W'));
    await tester.tap(_switchFor(l.overlayFieldCadence));
    await tester.pump();
    await tester.pump();
    expect(rpm(), findsOneWidget);
    expect(core.settings.getOverlayFields(), contains(OverlayField.cadence));
    await tester.tap(_switchFor(l.overlayFieldPower));
    await tester.pump();
    await tester.pump();
    expect(watts(), findsOneWidget);
    await tester.tap(_switchFor(l.overlayFieldCadence));
    await tester.tap(_switchFor(l.overlayFieldPower));
    await tester.pump();
    await tester.pump();
    expect(rpm(), findsNothing);
    expect(watts(), findsNothing);

    Finder ratio() => find.descendant(of: preview, matching: find.textContaining('×'));
    Finder plus() => find.descendant(of: preview, matching: find.byIcon(LucideIcons.plus));
    expect(ratio(), findsOneWidget);
    expect(plus(), findsOneWidget);

    await tester.tap(_switchFor(l.overlayFieldGearRatio));
    await tester.pump();
    await tester.pump();
    expect(ratio(), findsNothing);

    await tester.tap(_switchFor(l.overlayFieldControls));
    await tester.pump();
    await tester.pump();
    expect(plus(), findsNothing);
    expect(core.settings.getOverlayFields(), isEmpty);
  });

  // "Chainring × cog" only works with gears made by "Like my bike". The row
  // is always there, says so, and warns while the gears ridden aren't those.
  testWidgets('chainring × cog says it needs "Like my bike" gears', (tester) async {
    final (:proxy, :definition) = attachLiveTrainer();
    final saved = proxy.activeShiftingConfig;
    addTearDown(() => core.shiftingConfigs.upsert(saved));
    await _pump(tester, OverlaySettingsPage(device: proxy, definition: definition));
    await tester.tap(_switchFor(l.overlayEnabled));
    await tester.pump();
    await tester.pump();

    final setUp = find.byKey(const ValueKey('overlay-bike-gear-set-up'));
    expect(find.text(l.overlayFieldBikeGear), findsOneWidget, reason: 'shown before the preset was ever used');
    expect(find.text(l.overlayFieldBikeGearInactive(l.presetRealBike)), findsOneWidget);
    expect(setUp, findsOneWidget);

    final drivetrain = BikeDrivetrain.tryCreate([50, 34], [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30, 34])!;
    await applyRealBikeDrivetrain(definition, proxy, drivetrain);
    await tester.pump();
    expect(find.text(l.overlayFieldBikeGearHint(l.presetRealBike)), findsOneWidget);
    expect(find.text(l.overlayFieldBikeGearInactive(l.presetRealBike)), findsNothing);
    expect(setUp, findsNothing);

    // Gears changed by hand: no longer a real chainring and cog.
    definition.setGearRatios([for (final r in drivetrain.ratios) r * 1.1]);
    await tester.pump();
    expect(find.text(l.overlayFieldBikeGearInactive(l.presetRealBike)), findsOneWidget);
    expect(setUp, findsOneWidget);
  });

  // The size slider sits next to opacity: dragging previews the new size on
  // the open overlay, letting go keeps it.
  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('the size slider resizes the overlay and keeps the size (${platform.name})', (tester) async {
      debugHostPlatformOverride = platform;
      addTearDown(() => debugHostPlatformOverride = null);
      await core.settings.setOverlayScale(1.0);
      final (:proxy, :definition) = attachLiveTrainer();
      await _pump(tester, OverlaySettingsPage(device: proxy, definition: definition));

      expect(find.byKey(const ValueKey('overlay-size-slider')), findsNothing, reason: 'only while the overlay is on');
      await tester.tap(_switchFor(l.overlayEnabled));
      await tester.pump();
      await tester.pump();

      final slider = find.byKey(const ValueKey('overlay-size-slider'));
      await tester.ensureVisible(slider);
      await tester.pump();
      Finder percent(String text) => find.descendant(
        of: find.ancestor(of: slider, matching: find.byType(Row)).first,
        matching: find.text(text),
      );
      expect(percent('100%'), findsOneWidget);
      await tester.drag(slider, const Offset(120, 0));
      await tester.pump();
      // Saved once the slider settles.
      await tester.pump(const Duration(seconds: 1));

      expect(overlay.scales, isNotEmpty, reason: 'previewed on the open overlay while dragging');
      expect(overlay.scales.last, greaterThan(1.0));
      expect(core.settings.getOverlayScale(), overlay.scales.last, reason: 'kept on release');
      expect(percent('${(overlay.scales.last * 100).round()}%'), findsOneWidget);
    });
  }

  // Found on Windows: shadcn's Slider reports the value under the finger on
  // tap-down and skips onChangeEnd when the drag ends on the value it already
  // has, so the size kept was often not the one shown. And its divisions round
  // the absolute value, so the steps must divide 1.0.
  testWidgets('the size slider keeps the size it shows, in 5% steps', (tester) async {
    debugHostPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugHostPlatformOverride = null);
    await core.settings.setOverlayScale(1.0);
    final (:proxy, :definition) = attachLiveTrainer();
    await _pump(tester, OverlaySettingsPage(device: proxy, definition: definition));
    await tester.tap(_switchFor(l.overlayEnabled));
    await tester.pump();
    await tester.pump();

    final slider = find.byKey(const ValueKey('overlay-size-slider'));
    await tester.ensureVisible(slider);
    await tester.pump();
    for (final dx in [37.0, -80.0, 150.0]) {
      final g = await tester.startGesture(tester.getCenter(slider));
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await g.moveBy(Offset(dx / 5, 0));
        await tester.pump();
      }
      await g.up();
      await tester.pump(const Duration(seconds: 1));

      final shown = overlay.scales.last;
      expect(((shown * 100).round() % 5), 0, reason: '5% steps, got $shown');
      expect(core.settings.getOverlayScale(), closeTo(shown, 1e-9), reason: 'kept what the overlay shows');
    }
  });

  testWidgets('the size slider follows a size set on the overlay itself', (tester) async {
    debugHostPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugHostPlatformOverride = null);
    await core.settings.setOverlayScale(1.0);
    final (:proxy, :definition) = attachLiveTrainer();
    await _pump(tester, OverlaySettingsPage(device: proxy, definition: definition));
    await tester.tap(_switchFor(l.overlayEnabled));
    await tester.pump();
    await tester.pump();
    final slider = find.byKey(const ValueKey('overlay-size-slider'));
    await tester.ensureVisible(slider);
    await tester.pump();

    // The grip / window frame / pinch path saves the size through settings.
    await core.settings.setOverlayScale(1.7);
    await tester.pump();

    expect(
      find.descendant(of: find.ancestor(of: slider, matching: find.byType(Row)).first, matching: find.text('170%')),
      findsOneWidget,
    );
  });
}
