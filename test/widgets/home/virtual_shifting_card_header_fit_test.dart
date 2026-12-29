// Ride's virtual shifting card: the header's title and trainer name read
// whole beside (or above) the SIM / ERG switch — in Ride's narrow left column
// on a tablet or desktop (~295 px card) and on a 414 px phone — and the
// summary at the card's foot ("24 vitesses · Puissance …") is never cut.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/settings/virtual_shifting_settings_page.dart' show rideVirtualShiftingSummary;
import 'package:bike_control/widgets/home/ride_overlay_notice.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:bike_control/widgets/ui/bk_brand_band.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/widgets.dart' show EdgeInsets, KeyedSubtree, Semantics, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons;
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/live_trainer.dart';
import '../../helpers/text_breaks.dart';
import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  const locales = ['en', 'de', 'es', 'fr', 'it', 'pl', 'cs'];

  // Ride's two-column card on the 853 / 917 px store boards, and the card on
  // a 414 px phone (12 px page margin either side).
  for (final width in const [295.0, 390.0]) {
    for (final locale in locales) {
      testWidgets('${width.toInt()} px card: the header reads whole ($locale)', (tester) async {
        final definition = attachLiveTrainer(register: false).definition;
        for (final pass in const ['fonts', 'measured']) {
          await captureWidget(
            tester,
            name: 'vs_card_header_fit_${width.toInt()}_$locale',
            width: width,
            padding: const EdgeInsets.all(12),
            locales: [locale],
            builder: (_) => KeyedSubtree(
              key: ValueKey(pass),
              child: VirtualShiftingCard(
                definition: definition,
                trainerName: 'Smart Trainer',
                onOpenSettings: () {},
                onOpenTrainer: () {},
              ),
            ),
          );
        }
        for (final key in const ['ride-vs-settings-link', 'ride-vs-trainer-link']) {
          expectReadsWhole(tester, find.byKey(ValueKey(key)), reason: '[$locale] $key');
        }
        // On a phone, English keeps the switch beside the title, where a
        // rider's thumb knows it.
        if (locale == 'en' && width == 390) {
          expect(find.byKey(const ValueKey('ride-vs-header-stacked')), findsNothing);
          final title = tester.getRect(find.byKey(const ValueKey('ride-vs-settings-link')));
          final sim = tester.getRect(find.byKey(const ValueKey('ride-vs-mode-sim')));
          expect(sim.top, lessThan(title.bottom), reason: 'the switch sits beside the title');
        }
      });
    }
  }

  for (final locale in locales) {
    testWidgets('the summary line at a 414 px phone card\'s foot reads whole ($locale)', (tester) async {
      final definition = attachLiveTrainer(register: false).definition;
      for (final pass in const ['fonts', 'measured']) {
        await captureWidget(
          tester,
          name: 'vs_settings_line_fit_$locale',
          // The phone card's 390 less its 16 px padding either side.
          width: 358,
          locales: [locale],
          builder: (context) => KeyedSubtree(
            key: ValueKey(pass),
            child: RideSettingsLine(
              key: const ValueKey('line'),
              icon: LucideIcons.slidersHorizontal,
              text: rideVirtualShiftingSummary(context, definition),
              linkLabel: AppLocalizations.of(context).rideVsSettingsLink,
              onPressed: () {},
            ),
          ),
        );
      }
      expectReadsWhole(tester, find.byKey(const ValueKey('line')), reason: '[$locale]');
    });
  }

  // When the summary and the "Gear settings" link do not both fit on one line
  // (German on a phone: "24 Gänge · Zielleistung" beside "Gang-Einstellungen"),
  // the link becomes an icon so the summary keeps the line. Where both fit,
  // the link keeps its words.
  for (final (locale, width, compact) in const [('de', 358.0, true), ('en', 800.0, false)]) {
    testWidgets('${width.toInt()} px, $locale: the settings link is ${compact ? 'an icon' : 'words'}', (tester) async {
      final definition = attachLiveTrainer(register: false).definition;
      late String label;
      for (final pass in const ['fonts', 'measured']) {
        await captureWidget(
          tester,
          name: 'vs_settings_line_link_${locale}_${width.toInt()}',
          width: width,
          locales: [locale],
          builder: (context) {
            label = AppLocalizations.of(context).rideVsSettingsLink;
            return KeyedSubtree(
              key: ValueKey(pass),
              child: RideSettingsLine(
                key: const ValueKey('line'),
                icon: LucideIcons.slidersHorizontal,
                text: rideVirtualShiftingSummary(context, definition),
                linkLabel: label,
                onPressed: () {},
              ),
            );
          },
        );
      }
      expect(find.text(label), compact ? findsNothing : findsOneWidget);
      expect(find.byKey(const ValueKey('ride-settings-line-icon')), compact ? findsOneWidget : findsNothing);
      expectReadsWhole(tester, find.byKey(const ValueKey('line')), reason: '[$locale]');
    });
  }

  // A phone with Zone mode: SIM | ZONE | ERG drops to the trainer's line and
  // is the band's last row. It keeps air under it rather than sitting on the
  // band's edge (the 8.4 store screenshots).
  testWidgets('phone, SIM | ZONE | ERG on the trainer line: air under the switch', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final zone = ZoneModeController(() => prefs, ftpWatts: () => 250, proEnabled: () => true);
      final definition = attachLiveTrainer(register: false).definition;
      await captureWidget(
        tester,
        name: 'vs_card_header_zone_switch_air',
        // The card on the store capture's phone (1100 px at 3x).
        width: 343,
        padding: const EdgeInsets.all(12),
        locales: const ['en'],
        builder: (_) => VirtualShiftingCard(
          definition: definition,
          trainerName: 'Smart Trainer',
          zoneMode: zone,
          onOpenSettings: () {},
          onOpenTrainer: () {},
        ),
      );
      expect(find.byKey(const ValueKey('ride-vs-mode-zone')), findsOneWidget);
      final band = tester.getRect(find.byType(BkBrandBand));
      final track = tester.getRect(
        find.ancestor(of: find.byKey(const ValueKey('ride-vs-mode-sim')), matching: find.byType(Semantics)).first,
      );
      expect(band.bottom - track.bottom, greaterThanOrEqualTo(8), reason: 'the switch sits on the band\'s edge');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
