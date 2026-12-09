import 'package:bike_control/services/sensors/fake_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_hub.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime.utc(2026, 12, 8, 17);
  const power = SensorQuantity.power, heartRate = SensorQuantity.heartRate;

  FakeSensorSource meter(String id) =>
      FakeSensorSource(id: id, displayName: 'Meter $id', provides: {SensorQuantity.power, SensorQuantity.cadence});

  FakeSensorSource strap(String id) =>
      FakeSensorSource(id: id, displayName: 'Strap $id', provides: {SensorQuantity.heartRate});

  SensorHub hub() => SensorHub(now: () => now);

  test('a second sensor is recorded, never served', () {
    final h = hub();
    final pm = meter('pedals')..emit(power, 231, at: now);
    h.register(pm);
    h.selectCompare(power, 'pedals');

    expect(h.compareValue(power), 231);
    expect(h.compareName(power), 'Meter pedals');
    expect(h.isCompareSource('pedals'), isTrue);
    // The bridge keeps the trainer's own power.
    expect(h.selectionFor(power), isNull);
    expect(h.resolved(power).value, isNull);
  });

  test('heart rate compares a second strap beside the main one, each named', () {
    final h = hub();
    h.register(strap('chest')..emit(heartRate, 150, at: now));
    h.register(strap('watch')..emit(heartRate, 147, at: now));
    h.select(heartRate, 'chest');
    h.selectCompare(heartRate, 'watch');

    expect(h.resolved(heartRate).value, 150);
    expect(h.compareValue(heartRate), 147);
    expect(h.mainName(heartRate), 'Strap chest');
    expect(h.compareName(heartRate), 'Strap watch');
    expect(h.compareValue(power), isNull, reason: 'each quantity has its own pick');
  });

  test('nothing to compare without a pick, a registered sensor or a fresh reading', () {
    final h = hub();
    expect(h.compareValue(power), isNull);

    h.selectCompare(power, 'pedals');
    expect(h.compareValue(power), isNull, reason: 'not connected yet');

    final pm = meter('pedals')..emit(power, 200, at: now.subtract(const Duration(seconds: 30)));
    h.register(pm);
    expect(h.compareValue(power), isNull, reason: 'stale');
    expect(h.compareName(power), 'Meter pedals');
  });

  test('the sensor that already is the main source is not compared with itself', () {
    final h = hub();
    final pm = meter('pedals')..emit(power, 231, at: now);
    h.register(pm);
    h.selectCompare(power, 'pedals');
    h.select(power, 'pedals');

    expect(h.compareValue(power), isNull);
    expect(h.compareName(power), isNull);
  });

  test('a lapsed Pro stops the comparison without forgetting it', () {
    var pro = true;
    final h = hub()..isProEnabled = () => pro;
    h.register(meter('pedals')..emit(power, 231, at: now));
    h.selectCompare(power, 'pedals');

    pro = false;
    expect(h.compareValue(power), isNull);
    expect(h.compareSelection(power).value, 'pedals');

    pro = true;
    expect(h.compareValue(power), 231);
  });

  test('the picks survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings()..prefs = await SharedPreferences.getInstance();

    final first = hub()
      ..selectCompare(power, 'pedals')
      ..selectCompare(heartRate, 'watch');
    await first.persistSelections(settings);
    expect(settings.prefs.getString('compare_power_source'), 'pedals');

    final second = hub()..loadSelections(settings);
    expect(second.compareSelection(power).value, 'pedals');
    expect(second.compareSelection(heartRate).value, 'watch');
    expect(second.compareSelection(SensorQuantity.cadence).value, isNull);

    second.selectCompare(power, null);
    await second.persistSelections(settings);
    final third = hub()..loadSelections(settings);
    expect(third.compareSelection(power).value, isNull);
    expect(third.compareSelection(heartRate).value, 'watch');
  });
  group('the trainer as the sensor for comparison', () {
    SensorHub withTrainer({int? power = 205}) => hub()
      ..trainerReading = ((q) => q == SensorQuantity.power ? power : null)
      ..trainerName = () => 'KICKR CORE';

    test('records the trainer beside pedals that are the main source', () {
      final h = withTrainer();
      h.register(meter('pedals')..emit(power, 231, at: now));
      h.select(power, 'pedals');
      h.selectCompare(power, SensorHub.trainerSource);

      expect(h.resolved(power).value, 231, reason: 'the pedals stay the served power');
      expect(h.compareValue(power), 205);
      expect(h.compareName(power), 'KICKR CORE');
      expect(h.mainName(power), 'Meter pedals');
    });

    test('compares nothing while the trainer is the main source itself', () {
      final h = withTrainer()..selectCompare(power, SensorHub.trainerSource);
      expect(h.compareValue(power), isNull);
      expect(h.compareName(power), isNull);
    });

    test('compares nothing while the main sensor drops out and the trainer stands in', () {
      final h = withTrainer();
      h.register(meter('pedals')..emit(power, 231, at: now.subtract(const Duration(seconds: 30))));
      h.select(power, 'pedals');
      h.selectCompare(power, SensorHub.trainerSource);
      expect(h.compareValue(power), isNull);
    });

    test('nothing without a trainer reading', () {
      final h = withTrainer(power: null);
      h.register(meter('pedals')..emit(power, 231, at: now));
      h.select(power, 'pedals');
      h.selectCompare(power, SensorHub.trainerSource);
      expect(h.compareValue(power), isNull);
    });
  });

  group('picking the sensor for comparison as the main one swaps the two', () {
    test('pedals compared with the trainer become main, the trainer the comparison', () {
      final h = hub();
      h.register(meter('pedals')..emit(power, 231, at: now));
      h.selectCompare(power, 'pedals');

      h.selectMain(power, 'pedals');

      expect(h.selectionFor(power), 'pedals');
      expect(h.compareSelection(power).value, SensorHub.trainerSource);
    });

    test('and back: the trainer as main makes the pedals the comparison again', () {
      final h = hub();
      h.register(meter('pedals')..emit(power, 231, at: now));
      h.selectMain(power, 'pedals');
      h.selectCompare(power, SensorHub.trainerSource);

      h.selectMain(power, null);

      expect(h.selectionFor(power), isNull);
      expect(h.compareSelection(power).value, 'pedals');
    });

    test('two sensors swap too', () {
      final h = hub();
      h.register(strap('chest')..emit(heartRate, 150, at: now));
      h.register(strap('watch')..emit(heartRate, 147, at: now));
      h.selectMain(heartRate, 'chest');
      h.selectCompare(heartRate, 'watch');

      h.selectMain(heartRate, 'watch');

      expect(h.selectionFor(heartRate), 'watch');
      expect(h.compareSelection(heartRate).value, 'chest');
    });

    test('picking any other main sensor leaves the comparison alone', () {
      final h = hub();
      h.register(meter('a')..emit(power, 200, at: now));
      h.register(meter('b')..emit(power, 210, at: now));
      h.selectCompare(power, 'b');

      h.selectMain(power, 'a');

      expect(h.compareSelection(power).value, 'b');
    });
  });
}
