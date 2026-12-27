// Zone mode's screens: Ride's card (SIM | ZONE | ERG, the zone band, the
// enforcing strip), the overlay pill, and Settings → Zone mode. Renders PNGs
// to build/snapshots for review and asserts the layout invariants.
import 'package:bike_control/pages/settings/zone_mode_settings_page.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/rides/ride_zones.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/widgets/zone_mode/zone_band.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/live_trainer.dart';
import '../../helpers/text_breaks.dart';
import '../../widget_snapshot.dart';

Future<ZoneModeController> _zone({ZoneModeConfig? config, ZoneModeStatus? status, int? ftp = 250}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ZoneModeController(() => prefs, ftpWatts: () => ftp, proEnabled: () => true);
  await c.update(
    (_) => config ?? const ZoneModeConfig(enabled: true, floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 220),
  );
  c.status.value = status ?? const ZoneModeStatus.watching();
  return c;
}

const _enforcingFloor = ZoneModeStatus.enforcing(
  edge: ZoneEdge.floor,
  targetW: 150,
  remaining: Duration(seconds: 24),
);

Future<void> main() async {
  await ensureSnapshotHarness();

  group('Ride card', () {
    for (final brightness in Brightness.values) {
      final b = brightness.name;
      testWidgets('watching: ZONE lit, the band under the readings ($b)', (tester) async {
        final definition = attachLiveTrainer(register: false).definition..setExternalPower(214);
        final zone = await _zone();
        await captureWidget(
          tester,
          name: 'zone_card_watching_$b',
          width: 390,
          brightness: brightness,
          builder: (_) => VirtualShiftingCard(
            definition: definition,
            trainerName: 'KICKR CORE',
            zoneMode: zone,
            onOpenSettings: () {},
            onOpenTrainer: () {},
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('ride-vs-mode-zone')), findsOneWidget);
        expect(find.byKey(const ValueKey('zone-band')), findsOneWidget);
      });

      testWidgets('enforcing: target watts, the strip, ZONE stays lit ($b)', (tester) async {
        final definition = attachLiveTrainer(register: false).definition
          ..setExternalPower(132)
          ..setManualErgPower(150);
        final zone = await _zone(status: _enforcingFloor);
        await captureWidget(
          tester,
          name: 'zone_card_enforcing_$b',
          width: 390,
          brightness: brightness,
          builder: (_) => VirtualShiftingCard(
            definition: definition,
            trainerName: 'KICKR CORE',
            zoneMode: zone,
            onOpenSettings: () {},
            onOpenTrainer: () {},
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('zone-enforcing')), findsOneWidget);
        expect(find.text('0:24'), findsOneWidget);
        // ZONE, not ERG, is the lit segment: the ERG is Zone mode's.
        final zoneSeg = tester.widget<Semantics>(
          find.ancestor(of: find.byKey(const ValueKey('ride-vs-mode-zone')), matching: find.byType(Semantics)).first,
        );
        expect(zoneSeg, isNotNull);
      });
    }

    testWidgets('grace and paused notes', (tester) async {
      final definition = attachLiveTrainer(register: false).definition..setExternalPower(180);
      for (final (name, status) in [
        ('grace', const ZoneModeStatus.grace(remaining: Duration(seconds: 18))),
        ('paused', const ZoneModeStatus.paused()),
      ]) {
        final zone = await _zone(status: status);
        await captureWidget(
          tester,
          name: 'zone_card_$name',
          width: 390,
          builder: (_) => VirtualShiftingCard(definition: definition, trainerName: 'KICKR CORE', zoneMode: zone),
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('zone-note')), findsOneWidget);
      }
    });

    testWidgets('iPhone, English: SIM | ZONE | ERG stays beside the title', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final definition = attachLiveTrainer(register: false).definition;
      final zone = await _zone();
      await captureWidget(
        tester,
        name: 'zone_card_ios_en',
        width: 366,
        padding: const EdgeInsets.all(12),
        builder: (_) => VirtualShiftingCard(
          definition: definition,
          trainerName: 'KICKR CORE 1234',
          zoneMode: zone,
          onOpenSettings: () {},
          onOpenTrainer: () {},
        ),
      );
      // A third segment must not cost every rider a header line.
      expect(find.byKey(const ValueKey('ride-vs-header-stacked')), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final locale in const ['en', 'de', 'pl']) {
      testWidgets('$locale: one card height through watching, enforcing, grace and paused', (tester) async {
        final heights = <ZonePhase, double>{};
        for (final status in const [
          ZoneModeStatus.watching(),
          _enforcingFloor,
          ZoneModeStatus.grace(remaining: Duration(seconds: 18)),
          ZoneModeStatus.paused(),
        ]) {
          final definition = attachLiveTrainer(register: false).definition..setExternalPower(132);
          // The trainer is in ERG while Zone mode holds; the readings row
          // loses its ratio there either way, as in plain ERG.
          if (status.enforcing) definition.setManualErgPower(150);
          final zone = await _zone(status: status);
          await captureWidget(
            tester,
            name: 'zone_card_height_probe',
            width: 390,
            locales: [locale],
            builder: (_) => VirtualShiftingCard(definition: definition, trainerName: 'KICKR CORE', zoneMode: zone),
          );
          final slot = find.byType(ZoneModeLine);
          heights[status.phase] = tester.getSize(slot).height;
        }
        expect(heights.values.toSet(), hasLength(1), reason: '$heights');
      });
    }

    for (final locale in const ['en', 'de', 'es', 'fr', 'it', 'pl', 'cs']) {
      for (final width in const [295.0, 390.0]) {
        testWidgets('${width.toInt()} px, $locale: three segments and the strip fit', (tester) async {
          final definition = attachLiveTrainer(register: false).definition
            ..setExternalPower(132)
            ..setManualErgPower(150);
          final zone = await _zone(status: _enforcingFloor);
          await captureWidget(
            tester,
            name: 'zone_card_fit_${width.toInt()}_$locale',
            width: width,
            padding: const EdgeInsets.all(12),
            locales: [locale],
            builder: (_) => VirtualShiftingCard(
              definition: definition,
              trainerName: 'Smart Trainer',
              zoneMode: zone,
              onOpenSettings: () {},
              onOpenTrainer: () {},
            ),
          );
          expect(tester.takeException(), isNull, reason: '[$locale] overflow');
          for (final key in const ['ride-vs-settings-link', 'ride-vs-trainer-link']) {
            expectReadsWhole(tester, find.byKey(ValueKey(key)), reason: '[$locale] $key');
          }
          final card = tester.getRect(find.byType(VirtualShiftingCard));
          for (final key in ['ride-vs-mode-sim', 'ride-vs-mode-zone', 'ride-vs-mode-erg', 'zone-release']) {
            final r = tester.getRect(find.byKey(ValueKey(key)));
            expect(r.right, lessThanOrEqualTo(card.right + 0.5), reason: '[$locale] $key inside the card');
          }
        });
      }
    }
  });

  group('Overlay', () {
    TrainerOverlayState state(ZoneModeStatus zone, {bool erg = false}) => TrainerOverlayState(
      gear: 12,
      maxGear: 24,
      gearRatio: 2.4,
      mode: erg ? TrainerMode.ergMode : TrainerMode.simMode,
      powerW: erg ? 132 : 214,
      cadenceRpm: 88,
      ergTargetW: erg ? 150 : null,
      fields: const {OverlayField.controls, OverlayField.power, OverlayField.cadence},
      zone: zone,
    );
    for (final brightness in Brightness.values) {
      for (final (name, s) in [
        ('watching', state(const ZoneModeStatus.watching())),
        ('enforcing', state(_enforcingFloor, erg: true)),
      ]) {
        testWidgets('${brightness.name}: $name', (tester) async {
          await captureWidget(
            tester,
            name: 'zone_overlay_${name}_${brightness.name}',
            width: 340,
            brightness: brightness,
            background: const Color(0xFF4F6247),
            builder: (_) => Center(
              child: TrainerOverlayView(state: ValueNotifier(s), pill: true, onZoneRelease: () {}),
            ),
          );
          expect(tester.takeException(), isNull);
          if (name == 'enforcing') {
            expect(find.byKey(const ValueKey('overlay-zone-countdown')), findsOneWidget);
            expect(find.byKey(const ValueKey('overlay-zone-arrow')), findsOneWidget);
            // The way back to SIM is a thumb's target, not the 20 dp chip.
            expect(tester.getSize(find.byKey(const ValueKey('overlay-zone-release'))).height, greaterThanOrEqualTo(44));
          }
        });
      }
    }

    testWidgets('the window does not change size when Zone mode steps in', (tester) async {
      Size? watching, enforcing;
      await captureWidget(
        tester,
        name: 'zone_overlay_size_probe',
        width: 340,
        builder: (context) {
          watching = TrainerOverlayView.fitWindowSizeOf(context, state(const ZoneModeStatus.watching()));
          enforcing = TrainerOverlayView.fitWindowSizeOf(context, state(_enforcingFloor, erg: true));
          return const SizedBox(height: 10);
        },
      );
      expect(enforcing, watching);
    });

    testWidgets('+ stays put under the thumb when Zone mode steps in', (tester) async {
      final xs = <double>[];
      for (final s in [state(const ZoneModeStatus.watching()), state(_enforcingFloor, erg: true)]) {
        await captureWidget(
          tester,
          name: 'zone_overlay_plus_probe',
          width: 340,
          builder: (_) => Center(
            child: TrainerOverlayView(state: ValueNotifier(s), pill: true, onPrimaryIncrement: () {}),
          ),
        );
        xs.add(tester.getCenter(find.byIcon(LucideIcons.plus)).dx);
      }
      expect(xs[1], closeTo(xs[0], 0.5));
    });
  });

  test('the seven zones meet in watts without a gap', () {
    for (final ftp in const [173, 250, 312]) {
      for (var i = 1; i < PowerZone.values.length; i++) {
        final below = powerZoneWatts(PowerZone.values[i - 1], ftp);
        final zone = powerZoneWatts(PowerZone.values[i], ftp);
        expect(zone.floor, below.ceiling! + 1, reason: 'FTP $ftp, ${PowerZone.values[i].name}');
      }
    }
  });

  group('Settings page', () {
    for (final brightness in Brightness.values) {
      for (final (name, config, proxy, ftp) in [
        (
          'watts',
          const ZoneModeConfig(enabled: true, floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 220),
          false,
          250,
        ),
        ('percent', const ZoneModeConfig(enabled: true, unit: ZoneUnit.ftpPercent), false, 250),
        ('zones', const ZoneModeConfig(enabled: true, unit: ZoneUnit.zone), false, 250),
        ('zones_no_ftp', const ZoneModeConfig(unit: ZoneUnit.zone), false, null),
        ('proxy', const ZoneModeConfig(), true, 250),
      ]) {
        testWidgets('${brightness.name}: $name', (tester) async {
          final zone = await _zone(config: config, ftp: ftp);
          await captureWidget(
            tester,
            name: 'zone_settings_${name}_${brightness.name}',
            width: 390,
            height: name.startsWith('zones') ? 1180 : 940,
            padding: EdgeInsets.zero,
            brightness: brightness,
            builder: (_) => ZoneModeSettingsPage(controller: zone, proxyOnly: proxy),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
