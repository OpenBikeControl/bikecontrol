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
}
