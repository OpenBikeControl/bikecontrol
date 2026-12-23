// Ride's terrain: the line at the foot of the shifting card and the sheet.
// Renders PNGs to build/snapshots for review and asserts nothing overflows.
import 'package:bike_control/services/terrain/manual_terrain.dart';
import 'package:bike_control/widgets/home/ride_overlay_notice.dart';
import 'package:bike_control/widgets/home/ride_terrain.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/live_trainer.dart';
import '../../widget_snapshot.dart';

Future<ManualTerrain> _terrain(FitnessBikeDefinition definition) async {
  SharedPreferences.setMockInitialValues({'terrain_grade_001pct': 300, 'terrain_wind_kph': 10});
  final prefs = await SharedPreferences.getInstance();
  return ManualTerrain(prefs: () => prefs, definition: () => definition, trainerAppConnected: () => false);
}

Widget _footer(FitnessBikeDefinition definition, ManualTerrain terrain) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  mainAxisSize: MainAxisSize.min,
  children: [
    RideTerrainLine(definition: definition, terrain: terrain, live: false),
    RideSettingsLine(
      icon: LucideIcons.slidersHorizontal,
      text: '24 gears · Target power',
      linkLabel: 'Gear settings',
      onPressed: () {},
    ),
  ],
);

Future<void> main() async {
  await ensureSnapshotHarness();

  for (final brightness in Brightness.values) {
    final b = brightness.name;

    testWidgets('card: the rider\'s terrain line ($b)', (tester) async {
      final definition = attachLiveTrainer(register: false).definition..setExternalPower(212);
      final terrain = await _terrain(definition);
      await captureWidget(
        tester,
        name: 'ride_terrain_card_$b',
        width: 390,
        brightness: brightness,
        locales: const ['en', 'de'],
        builder: (_) => VirtualShiftingCard(
          definition: definition,
          trainerName: 'KICKR 5A39',
          onOpenSettings: () {},
          onOpenTrainer: () {},
          footer: _footer(definition, terrain),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('ride-terrain-line')), findsOneWidget);
    });

    testWidgets('sheet ($b)', (tester) async {
      final definition = attachLiveTrainer(register: false).definition;
      final terrain = await _terrain(definition);
      await captureWidget(
        tester,
        name: 'ride_terrain_sheet_$b',
        width: 390,
        brightness: brightness,
        locales: const ['en', 'de'],
        builder: (_) => Padding(
          padding: const EdgeInsets.all(20),
          child: RideTerrainForm(terrain: terrain, onDone: () {}),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
