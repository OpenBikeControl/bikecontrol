// ERG in % FTP and the companion page's Ride data layout, as a rider sees
// them: the settings rows, the Ride card's target, and the big readings.
// Writes build/snapshots/erg_ftp_*.png for review.
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/pages/button_simulator.dart';
import 'package:bike_control/pages/companion/companion_layout.dart';
import 'package:bike_control/pages/settings/virtual_shifting_settings_page.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'helpers/live_trainer.dart';
import 'widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  setUp(() async {
    await core.rides.prefs.setFtpWatts(250);
    ErgPowerStepping.ftpWatts = () => core.rides.prefs.ftpWatts;
  });
  tearDown(() async {
    ErgPowerStepping.ftpWatts = () => null;
    await core.rides.prefs.setFtpWatts(null);
    core.rides.recorder.live.value = null;
    core.rides.recorder.elapsed.value = Duration.zero;
    await core.settings.setCompanionLayout(null, landscape: false);
  });

  testWidgets('settings: ERG target in % FTP shows the FTP and percent steps', (tester) async {
    final (:proxy, :definition) = attachLiveTrainer();
    await core.shiftingConfigs.upsert(
      ShiftingConfig.defaults(trainerKey: proxy.trainerKey).copyWith(ergUnit: ErgUnit.ftpPercent, ergStepPct: 5),
    );
    await captureWidget(
      tester,
      name: 'erg_ftp_settings',
      width: 414,
      height: 860,
      padding: EdgeInsets.zero,
      settle: false,
      builder: (_) => VirtualShiftingSettingsPage(definition: definition, device: proxy),
      beforeCapture: (tester) async {
        await tester.ensureVisible(find.byKey(const ValueKey('vs-erg-unit')));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    expect(find.byKey(const ValueKey('vs-erg-ftp')), findsOneWidget);
    expect(find.byKey(const ValueKey('vs-erg-step-pct')), findsOneWidget);
    expect(find.byKey(const ValueKey('vs-erg-step')), findsNothing);
    expect(find.text('5 %'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Ride card (${brightness.name}): the ERG target in % with its watts, readings link to ride data', (
      tester,
    ) async {
      final (:proxy, :definition) = attachLiveTrainer(register: false);
      definition
        ..setErgPreferences(unit: ErgUnit.ftpPercent, stepPct: 5)
        ..setManualErgPower(213)
        ..setExternalPower(214)
        ..setExternalCadence(92)
        ..setExternalHeartRate(148);
      var opened = 0;
      await captureWidget(
        tester,
        name: 'erg_ftp_card_${brightness.name}',
        width: 380,
        brightness: brightness,
        settle: false,
        builder: (_) => VirtualShiftingCard(
          definition: definition,
          trainerName: 'KICKR CORE',
          layout: VsCardLayout.stacked,
          onOpenRideData: () => opened++,
        ),
      );
      expect(find.text('85%'), findsOneWidget);
      expect(find.text('213 W'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ride-vs-open-ride-data')));
      expect(opened, 1);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('Ride card (${brightness.name}): hovering the readings shows the link\'s wash', (tester) async {
      final (:proxy, :definition) = attachLiveTrainer(register: false);
      definition
        ..setExternalPower(214)
        ..setExternalCadence(92);
      AnimatedOpacity wash() => tester.widget<AnimatedOpacity>(
        find.descendant(of: find.byKey(const ValueKey('ride-vs-open-ride-data')), matching: find.byType(AnimatedOpacity)),
      );
      await captureWidget(
        tester,
        name: 'ride_card_hover_${brightness.name}',
        width: 380,
        brightness: brightness,
        settle: false,
        builder: (_) => VirtualShiftingCard(
          definition: definition,
          trainerName: 'KICKR CORE',
          layout: VsCardLayout.stacked,
          onOpenRideData: () {},
        ),
        beforeCapture: (tester) async {
          expect(wash().opacity, 0);
          // A desktop's mouse; the test binding starts in touch mode.
          FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
          addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
          final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('ride-vs-open-ride-data'))));
          // One frame starts the fade, the next runs it to the end.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
      expect(wash().opacity, 1);
    });
  }

  for (final (zones, brightness) in [(true, Brightness.light), (true, Brightness.dark), (false, Brightness.light)]) {
    testWidgets('companion from the Ride card (${brightness.name}, zones: $zones): the Ride data layout', (tester) async {
      await core.rides.prefs.setMaxHeartRateBpm(zones ? 185 : null);
      if (!zones) await core.rides.prefs.setFtpWatts(null);
      addTearDown(() => core.rides.prefs.setMaxHeartRateBpm(null));
      core.settings.setTrainerApp(Rouvy());
      core.settings.setKeyMap(Rouvy());
      final (:proxy, :definition) = attachLiveTrainer();
      definition
        ..setErgPreferences(unit: ErgUnit.ftpPercent, stepPct: 5)
        ..setManualErgPower(213)
        ..setExternalPower(214)
        ..setExternalCadence(92)
        ..setExternalHeartRate(148);
      core.rides.recorder.elapsed.value = const Duration(minutes: 42, seconds: 17);
      core.rides.recorder.live.value = const LiveRideStats(avgPowerW: 205, speedKph: 31.2, distanceKm: 18.4);
      await captureWidget(
        tester,
        name: 'erg_ftp_companion_${brightness.name}${zones ? '' : '_no_zones'}',
        width: 414,
        height: 860,
        padding: EdgeInsets.zero,
        settle: false,
        brightness: brightness,
        builder: (_) => const ButtonSimulator(startWithRideData: true),
        beforeCapture: (tester) async {
          // The sensor sync clears what a test sets before the page mounts.
          definition.setExternalHeartRate(148);
          await tester.pump();
        },
      );
      for (final kind in [
        CompanionTileKind.heartRate,
        CompanionTileKind.rideTime,
        CompanionTileKind.distance,
        CompanionTileKind.speed,
      ]) {
        expect(find.byKey(ValueKey('companion-info-${kind.name}')), findsOneWidget, reason: kind.name);
      }
      expect(find.text('148 bpm'), findsOneWidget);
      // The four small readings share one card; with zones, power and heart
      // rate keep their own, without they share one too.
      expect(find.byKey(const ValueKey('companion-group-t3')), findsOneWidget);
      expect(find.byKey(const ValueKey('companion-group-t1')), zones ? findsNothing : findsOneWidget);
      expect(find.byKey(const ValueKey('companion-zone-chip')), zones ? findsNWidgets(2) : findsNothing);
      expect(find.text('42:17'), findsOneWidget);
      // Without an FTP the ERG target stays in watts.
      expect(find.text(zones ? '85%' : '213 W'), findsOneWidget);
      expect(find.text(zones ? 'ERG · 213 W' : 'ERG'), findsOneWidget);
    });
  }

  testWidgets('companion in a low window: the small readings move beside their labels, still readable', (
    tester,
  ) async {
    await core.rides.prefs.setMaxHeartRateBpm(185);
    addTearDown(() => core.rides.prefs.setMaxHeartRateBpm(null));
    core.settings.setTrainerApp(Rouvy());
    core.settings.setKeyMap(Rouvy());
    final (:proxy, :definition) = attachLiveTrainer();
    definition
      ..setExternalPower(58)
      ..setExternalCadence(94)
      ..setExternalHeartRate(143);
    core.rides.recorder.elapsed.value = const Duration(seconds: 13);
    core.rides.recorder.live.value = const LiveRideStats(avgPowerW: 60, speedKph: 11.8, distanceKm: 0.04);
    await captureWidget(
      tester,
      name: 'companion_low_window',
      width: 440,
      height: 620,
      padding: EdgeInsets.zero,
      settle: false,
      builder: (_) => const ButtonSimulator(startWithRideData: true),
      beforeCapture: (tester) async {
        definition.setExternalHeartRate(143);
        await tester.pump();
      },
    );
    for (final kind in [
      CompanionTileKind.cadence,
      CompanionTileKind.rideTime,
      CompanionTileKind.distance,
      CompanionTileKind.speed,
    ]) {
      // The drawn (scaled) height, not the text's own.
      final rect = tester.getRect(find.byKey(ValueKey('companion-info-${kind.name}')));
      expect(rect.height, greaterThan(18), reason: kind.name);
    }
  });
}
