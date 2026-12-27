import 'package:bike_control/services/terrain/manual_terrain.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  late SharedPreferences prefs;
  late FitnessBikeDefinition? definition;
  late bool appConnected;
  late List<List<int>> writes;
  late bool bikeControlIsTarget;

  FitnessBikeDefinition makeDefinition() => FitnessBikeDefinition(
    connectedDevice: BleDevice(deviceId: 't', name: 'T'),
    connectedDeviceServices: const <BleService>[],
    data: ValueNotifier<String>(''),
  );

  ManualTerrain make() => ManualTerrain(
    prefs: () => prefs,
    definition: () => definition,
    trainerAppConnected: () => appConnected,
    bikeControlIsTarget: () => bikeControlIsTarget,
    onWrite: writes.add,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    definition = makeDefinition();
    appConnected = false;
    bikeControlIsTarget = true;
    writes = [];
  });

  group('the rider\'s values', () {
    test('start flat and still', () {
      final terrain = make();
      expect(terrain.grade001Pct, 0);
      expect(terrain.windKph, 0);
      expect(terrain.isFlat, isTrue);
    });

    test('snap the grade to 0.5 % steps inside -10 % .. +20 %', () {
      final terrain = make();
      terrain.setGrade001Pct(320);
      expect(terrain.grade001Pct, 300);
      terrain.setGrade001Pct(5000);
      expect(terrain.grade001Pct, ManualTerrain.maxGrade001Pct);
      terrain.setGrade001Pct(-5000);
      expect(terrain.grade001Pct, ManualTerrain.minGrade001Pct);
    });

    test('keep the wind inside ±30 km/h', () {
      final terrain = make();
      terrain.setWindKph(80);
      expect(terrain.windKph, 30);
      terrain.setWindKph(-80);
      expect(terrain.windKph, -30);
    });

    test('are remembered', () {
      make()
        ..setGrade001Pct(450)
        ..setWindKph(-12);
      final again = make();
      expect(again.grade001Pct, 450);
      expect(again.windKph, -12);
    });

    test('are read once the settings are ready', () async {
      SharedPreferences? ready;
      final terrain = ManualTerrain(
        prefs: () => ready,
        definition: () => definition,
        trainerAppConnected: () => appConnected,
      );
      expect(terrain.grade001Pct, 0);
      await prefs.setInt('terrain_grade_001pct', 450);
      ready = prefs;
      expect(terrain.grade001Pct, 450);
    });

    test('tell listeners', () {
      final terrain = make();
      var calls = 0;
      terrain.addListener(() => calls++);
      terrain.setGrade001Pct(300);
      terrain.setGrade001Pct(300);
      expect(calls, 1);
    });
  });

  group('the trainer', () {
    test('gets the grade like a trainer app sends it', () {
      final terrain = make()..setGrade001Pct(300);
      terrain.apply();
      expect(definition!.appGrade.value, 300);
      expect(writes.last, [0x11, 0, 0, 300 & 0xff, 300 >> 8, 0, 0]);
    });

    test('a descent goes out as a negative grade', () {
      make()
        ..setGrade001Pct(-450)
        ..apply();
      expect(definition!.appGrade.value, -450);
    });

    test('the grade is re-stated every tick, as apps do', () {
      final terrain = make()..setGrade001Pct(300);
      final first = writes.length;
      terrain.apply();
      terrain.apply();
      expect(writes, hasLength(first + 2));
    });

    test('nothing is sent while the terrain was never changed', () {
      make().apply();
      expect(writes, isEmpty);
    });

    test('back to flat, the trainer is levelled, then left alone', () {
      final terrain = make()..setGrade001Pct(300);
      terrain.apply();
      terrain.setGrade001Pct(0);
      for (var i = 0; i < 20; i++) {
        terrain.apply();
      }
      expect(definition!.appGrade.value, 0);
      expect(definition!.simGrade.value, 0);
      final levelled = writes.length;
      terrain.apply();
      expect(writes, hasLength(levelled));
    });

    test('a connected trainer app owns the terrain: nothing is sent', () {
      appConnected = true;
      make()
        ..setGrade001Pct(300)
        ..setWindKph(10)
        ..apply();
      expect(writes, isEmpty);
      expect(definition!.appGrade.value, 0);
    });

    test('when the app leaves, the rider\'s terrain comes back', () {
      appConnected = true;
      final terrain = make()..setGrade001Pct(300);
      terrain.apply();
      appConnected = false;
      terrain.apply();
      expect(definition!.appGrade.value, 300);
    });

    test('a new trainer gets the terrain too', () {
      final terrain = make()..setGrade001Pct(300);
      terrain.apply();
      definition = makeDefinition();
      terrain.apply();
      expect(definition!.appGrade.value, 300);
    });

    test('another target trainer app: nothing is sent', () {
      bikeControlIsTarget = false;
      final terrain = make()
        ..setGrade001Pct(300)
        ..apply();
      expect(writes, isEmpty);
      expect(terrain.inCharge, isFalse);
    });

    test('picking another trainer app levels the slope before that app connects', () {
      final terrain = make()..setGrade001Pct(300);
      for (var i = 0; i < 20; i++) {
        terrain.apply();
      }
      expect(definition!.appGrade.value, 300);
      bikeControlIsTarget = false;
      for (var i = 0; i < 20; i++) {
        terrain.apply();
      }
      expect(definition!.appGrade.value, 0);
      expect(definition!.simGrade.value, 0);
      final levelled = writes.length;
      terrain.apply();
      expect(writes, hasLength(levelled), reason: 'then the grade is left to the app');
    });

    test('an app that connects keeps its own grade', () {
      final terrain = make()..setGrade001Pct(300);
      terrain.apply();
      appConnected = true;
      final before = writes.length;
      terrain.apply();
      expect(writes, hasLength(before));
    });

    test('in charge only with BikeControl as the target and no app connected', () {
      final terrain = make();
      expect(terrain.inCharge, isTrue);
      appConnected = true;
      expect(terrain.inCharge, isFalse);
    });

    test('no trainer: nothing to do', () {
      definition = null;
      make()
        ..setGrade001Pct(300)
        ..apply();
      expect(writes, isEmpty);
    });
  });

  group('wind', () {
    test('converts km/h to m/s', () {
      expect(ManualTerrain.windMs(36), 10);
      expect(ManualTerrain.windMs(0), isNull);
      expect(ManualTerrain.windMs(-18), -5);
    });
  });
}
