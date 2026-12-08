import 'package:bike_control/services/sensors/fake_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_hub.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime.utc(2026, 12, 8, 17);

  FakeSensorSource meter(String id) =>
      FakeSensorSource(id: id, displayName: 'Meter $id', provides: {SensorQuantity.power, SensorQuantity.cadence});

  SensorHub hub() => SensorHub(now: () => now);

  test('a second power meter is recorded, never served', () {
    final h = hub();
    final pm = meter('pedals')..emit(SensorQuantity.power, 231, at: now);
    h.register(pm);
    h.selectComparePower('pedals');

    expect(h.comparePowerW(), 231);
    expect(h.comparePowerName(), 'Meter pedals');
    // The bridge keeps the trainer's own power.
    expect(h.selectionFor(SensorQuantity.power), isNull);
    expect(h.resolved(SensorQuantity.power).value, isNull);
  });

  test('nothing to compare without a pick, a registered meter or a fresh reading', () {
    final h = hub();
    expect(h.comparePowerW(), isNull);

    h.selectComparePower('pedals');
    expect(h.comparePowerW(), isNull, reason: 'not connected yet');

    final pm = meter('pedals')..emit(SensorQuantity.power, 200, at: now.subtract(const Duration(seconds: 30)));
    h.register(pm);
    expect(h.comparePowerW(), isNull, reason: 'stale');
    expect(h.comparePowerName(), 'Meter pedals');
  });

  test('the meter that already is the main power source is not compared with itself', () {
    final h = hub();
    final pm = meter('pedals')..emit(SensorQuantity.power, 231, at: now);
    h.register(pm);
    h.selectComparePower('pedals');
    h.select(SensorQuantity.power, 'pedals');

    expect(h.comparePowerW(), isNull);
    expect(h.comparePowerName(), isNull);
  });

  test('a lapsed Pro stops the comparison without forgetting it', () {
    var pro = true;
    final h = hub()..isProEnabled = () => pro;
    h.register(meter('pedals')..emit(SensorQuantity.power, 231, at: now));
    h.selectComparePower('pedals');

    pro = false;
    expect(h.comparePowerW(), isNull);
    expect(h.comparePowerSelection.value, 'pedals');

    pro = true;
    expect(h.comparePowerW(), 231);
  });

  test('the pick survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings()..prefs = await SharedPreferences.getInstance();

    final first = hub()..selectComparePower('pedals');
    await first.persistSelections(settings);

    final second = hub()..loadSelections(settings);
    expect(second.comparePowerSelection.value, 'pedals');

    second.selectComparePower(null);
    await second.persistSelections(settings);
    expect((hub()..loadSelections(settings)).comparePowerSelection.value, isNull);
  });
}
