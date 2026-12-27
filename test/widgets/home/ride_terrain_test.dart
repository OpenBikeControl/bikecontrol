// Ride's terrain: the line at the foot of the shifting card and the sheet it
// opens, where a rider without a trainer app sets the slope and wind.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/terrain/manual_terrain.dart';
import 'package:bike_control/widgets/home/ride_terrain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  late SharedPreferences prefs;
  late FitnessBikeDefinition definition;
  late bool appConnected;
  late bool bikeControlIsTarget;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    definition = FitnessBikeDefinition(
      connectedDevice: BleDevice(deviceId: 't', name: 'T'),
      connectedDeviceServices: const <BleService>[],
      data: ValueNotifier<String>(''),
    );
    appConnected = false;
    bikeControlIsTarget = true;
  });

  ManualTerrain makeTerrain() => ManualTerrain(
    prefs: () => prefs,
    definition: () => definition,
    trainerAppConnected: () => appConnected,
    bikeControlIsTarget: () => bikeControlIsTarget,
  );

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [...ShadcnLocalizations.localizationsDelegates, AppLocalizations.delegate],
        supportedLocales: const [Locale('en')],
        home: Scaffold(child: Padding(padding: const EdgeInsets.all(12), child: child)),
      ),
    );
    await tester.pump();
  }

  /// A terrain change paces its write to the trainer on a timer; let it run out.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  group('the line', () {
    testWidgets('sums up a flat road in still air', (tester) async {
      await pump(tester, RideTerrainLine(definition: definition, terrain: makeTerrain(), live: false));
      expect(find.byKey(const ValueKey('ride-terrain-line')), findsOneWidget);
      expect(find.textContaining('Flat road · still air'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('sums up the rider\'s slope and wind', (tester) async {
      final terrain = makeTerrain()
        ..setGrade001Pct(300)
        ..setWindKph(10);
      await pump(tester, RideTerrainLine(definition: definition, terrain: terrain, live: false));
      expect(find.textContaining('3.0 % climb · 10 km/h headwind'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('a descent and a tailwind read as such', (tester) async {
      final terrain = makeTerrain()
        ..setGrade001Pct(-200)
        ..setWindKph(-5);
      await pump(tester, RideTerrainLine(definition: definition, terrain: terrain, live: false));
      expect(find.textContaining('2.0 % descent · 5 km/h tailwind'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('is gone in ERG', (tester) async {
      definition.setManualErgPower(200);
      await pump(tester, RideTerrainLine(definition: definition, terrain: makeTerrain(), live: false));
      expect(find.byKey(const ValueKey('ride-terrain-line')), findsNothing);
      await settle(tester);
    });

    testWidgets('is gone while a trainer app owns the terrain', (tester) async {
      appConnected = true;
      await pump(tester, RideTerrainLine(definition: definition, terrain: makeTerrain(), live: false));
      expect(find.byKey(const ValueKey('ride-terrain-line')), findsNothing);
      await settle(tester);
    });

    testWidgets('is gone when the target trainer app is not BikeControl', (tester) async {
      bikeControlIsTarget = false;
      await pump(tester, RideTerrainLine(definition: definition, terrain: makeTerrain(), live: false));
      expect(find.byKey(const ValueKey('ride-terrain-line')), findsNothing);
      await settle(tester);
    });

    testWidgets('opens the sheet', (tester) async {
      await pump(tester, RideTerrainLine(definition: definition, terrain: makeTerrain(), live: false));
      await tester.tap(find.byKey(const ValueKey('ride-terrain-line')));
      await tester.pumpAndSettle();
      expect(find.byType(RideTerrainForm), findsOneWidget);
      await settle(tester);
    });
  });

  group('the sheet', () {
    testWidgets('a preset sets the slope on the trainer', (tester) async {
      final terrain = makeTerrain();
      await pump(tester, RideTerrainForm(terrain: terrain));
      await tester.tap(find.byKey(const ValueKey('ride-terrain-preset-300')));
      await tester.pump();
      expect(terrain.grade001Pct, 300);
      expect(definition.appGrade.value, 300);
      expect(find.text('+3.0 %'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('shows the wind it is set to', (tester) async {
      final terrain = makeTerrain()..setWindKph(-12);
      await pump(tester, RideTerrainForm(terrain: terrain));
      expect(find.text('12 km/h tailwind'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('fits a phone without overflowing', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      await pump(tester, RideTerrainForm(terrain: makeTerrain()..setGrade001Pct(800), onDone: () {}));
      expect(tester.takeException(), isNull);
      await settle(tester);
    });
  });
}
