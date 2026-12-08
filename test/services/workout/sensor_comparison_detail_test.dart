import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/workout/sensor_comparison_detail.dart';
import 'package:bike_control/services/workout/workout_sample.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 8, 17);

  WorkoutSample s(int second, int? p, int? p2) =>
      WorkoutSample(timestamp: t0.add(Duration(seconds: second)), powerW: p, comparePowerW: p2);

  SensorComparisonDetail power(List<WorkoutSample> samples) =>
      SensorComparisonDetail.fromSamples(samples, SensorQuantity.power);

  test('both meters per step, only over the seconds both reported', () {
    final d = power([
      for (var i = 0; i < 10; i++) s(i, 200, 190),
      s(10, 300, null), // the second meter dropped out
      for (var i = 11; i < 20; i++) s(i, 250, 240),
    ]);
    expect(d.stepSeconds, SensorComparisonDetail.minStepSeconds);
    expect(d.main, [200, 200, 250, 250]);
    expect(d.second, [190, 190, 240, 240]);
  });

  test('a long ride gets at most maxPoints steps; a pause leaves a gap', () {
    final d = power([
      for (var i = 0; i < 1800; i++) s(i, 200, 190),
      for (var i = 2400; i < 4800; i++) s(i, 200, 190),
    ]);
    expect(d.main.length, lessThanOrEqualTo(SensorComparisonDetail.maxPoints));
    expect(d.stepSeconds, 20);
    expect(d.main[100], isNull, reason: 'paused at 2000 s');
    expect(d.main.first, 200);
  });

  test('the difference by power: bands of 50 W by the average of both, short ones and coasting left out', () {
    final d = power([
      for (var i = 0; i < 120; i++) s(i, 210, 200), // band 200
      for (var i = 120; i < 240; i++) s(i, 330, 300), // band 300
      for (var i = 240; i < 270; i++) s(i, 520, 500), // 30 s: too short
      for (var i = 270; i < 400; i++) s(i, 0, 0), // coasting
    ]);
    expect(d.bands.map((b) => b.from), [200, 300]);
    expect(d.bands.first.to, 250);
    expect(d.bands.first.seconds, 120);
    expect(d.bands.first.differencePct, closeTo(5, 0.01));
    expect(d.bands.last.differencePct, closeTo(10, 0.01));
  });

  test("each meter's own best efforts, for the durations the ride is long enough for", () {
    final d = power([
      for (var i = 0; i < 100; i++) s(i, 200, 190),
      for (var i = 100; i < 105; i++) s(i, 600, 560),
      for (var i = 105; i < 200; i++) s(i, 200, i == 150 ? null : 190),
    ]);
    expect(d.peaks.map((p) => p.seconds), [5, 60]);
    expect(d.peaks.first.mainW, 600);
    expect(d.peaks.first.secondW, 560);
    expect(d.peaks.first.differencePct, closeTo(7.14, 0.01));
    // A dropout counts as 0 W.
    expect(d.peaks[1].secondW, lessThan(d.peaks[1].mainW));
  });

  test('heart rate: bands of 10 bpm, no best efforts', () {
    final d = SensorComparisonDetail.fromSamples([
      for (var i = 0; i < 120; i++)
        WorkoutSample(timestamp: t0.add(Duration(seconds: i)), heartRateBpm: 142, compareHeartRateBpm: 140),
    ], SensorQuantity.heartRate);
    expect(d.main.first, 142);
    expect(d.second.first, 140);
    expect(d.bands.single.from, 140);
    expect(d.bands.single.to, 150);
    expect(d.peaks, isEmpty);
  });

  test('no second sensor: nothing paired', () {
    final d = power([for (var i = 0; i < 100; i++) s(i, 200, null)]);
    expect(d.hasPaired, isFalse);
    expect(d.bands, isEmpty);
    expect(d.peaks, isEmpty);
    expect(power(const []).hasPaired, isFalse);
  });
}
