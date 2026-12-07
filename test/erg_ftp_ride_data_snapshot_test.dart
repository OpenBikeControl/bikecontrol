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
    testWidgets('companion from the Ride card (${brightness.name}): the Ride data layout', (tester) async {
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
        name: 'erg_ftp_companion_${brightness.name}',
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
      expect(find.text('42:17'), findsOneWidget);
      expect(find.text('85 %'), findsOneWidget);
      expect(find.text('ERG · 213 W'), findsOneWidget);
    });
  }
}
