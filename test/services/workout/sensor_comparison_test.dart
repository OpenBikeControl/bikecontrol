import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/workout/fit_reader.dart';
import 'package:bike_control/services/workout/fit_writer.dart';
import 'package:bike_control/services/workout/trainer_metrics.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:bike_control/services/workout/workout_sample.dart';
import 'package:bike_control/services/workout/workout_summary.dart';
import 'package:fake_async/fake_async.dart';
import 'package:fit_tool/fit_tool.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Second sensors recorded beside the main power, heart rate and cadence,
/// from the recorder through the summary and the .fit back to the ride.
void main() {
  final start = DateTime.utc(2026, 12, 8, 17);
  const power = SensorQuantity.power, heartRate = SensorQuantity.heartRate, cadence = SensorQuantity.cadence;

  WorkoutSample s(int sec, {int? p, int? p2, int? h, int? h2, int? c, int? c2}) => WorkoutSample(
    timestamp: start.add(Duration(seconds: sec)),
    powerW: p,
    comparePowerW: p2,
    heartRateBpm: h,
    compareHeartRateBpm: h2,
    cadenceRpm: c,
    compareCadenceRpm: c2,
  );

  test('the recorder samples each second sensor beside its main reading and keeps the names', () {
    fakeAsync((async) {
      final values = <SensorQuantity, int?>{};
      final names = <SensorQuantity, String?>{};
      final mains = <SensorQuantity, String?>{};
      final rec = WorkoutRecorder(nowProvider: () => start.add(async.elapsed));
      rec.start(
        TrainerMetrics(
          powerW: ValueNotifier<int?>(200),
          cadenceRpm: ValueNotifier(90),
          speedKph: ValueNotifier(null),
          heartRateBpm: ValueNotifier(140),
        ).withCompare(value: (q) => values[q], name: (q) => names[q], mainName: (q) => mains[q]),
      );
      async.elapse(const Duration(seconds: 1));
      values[power] = 190;
      names[power] = 'Assioma';
      values[heartRate] = 138;
      names[heartRate] = 'Apple Watch';
      mains[heartRate] = 'HRM-Pro';
      async.elapse(const Duration(seconds: 1));
      // The sensors dropped: their names stay with the ride.
      values.clear();
      names.clear();
      mains.clear();
      async.elapse(const Duration(seconds: 1));

      final result = rec.stop();
      expect([for (final x in result.samples) x.comparePowerW], [null, 190, null]);
      expect([for (final x in result.samples) x.compareHeartRateBpm], [null, 138, null]);
      expect([for (final x in result.samples) x.compareCadenceRpm], [null, null, null]);
      expect([for (final x in result.samples) x.powerW], [200, 200, 200]);
      expect(result.compareNames, {power: 'Assioma', heartRate: 'Apple Watch'});
      expect(result.compareMainNames, {heartRate: 'HRM-Pro'});
      expect(result.summary.comparisons.keys, unorderedEquals([power, heartRate]));
      expect(result.summary.comparisons[heartRate]!.mainName, 'HRM-Pro');
    });
  });

  test('a ride without a second sensor has no comparison', () {
    final summary = WorkoutSummary.fromSamples(
      [s(0, p: 200), s(1, p: 210)],
      startedAt: start,
      activeDuration: const Duration(seconds: 2),
    );
    expect(summary.comparisons, isEmpty);
    expect(summary.chart!.hasComparePower, isFalse);
    expect(WorkoutSummary.fromJson(summary.toJson()).comparisons, isEmpty);
  });

  test('the comparison averages both sensors over the seconds both reported', () {
    final samples = [
      s(0, p: 200), // second meter not yet connected
      s(1, p: 200, p2: 190),
      s(2, p: 220, p2: 210),
      s(3, p2: 400), // trainer dropout
    ];
    final summary = WorkoutSummary.fromSamples(
      samples,
      startedAt: start,
      activeDuration: const Duration(seconds: 4),
      compareNames: {power: 'Assioma'},
    );
    final c = summary.comparisons[power]!;
    expect(c.name, 'Assioma');
    expect(c.mainName, isNull, reason: 'the trainer gave the main power');
    expect(c.avg, 267); // every second it reported
    expect(c.max, 400);
    expect(c.pairedSeconds, 2);
    expect(c.pairedMainAvg, 210);
    expect(c.pairedCompareAvg, 200);
    expect(c.differencePct, closeTo(5.0, 0.001)); // main reads 5 % above the meter
    expect(summary.chart!.hasComparePower, isTrue);
    expect(summary.chart!.comparePower.whereType<int>(), isNotEmpty);

    final back = WorkoutSummary.fromJson(summary.toJson());
    expect(back.comparisons[power]!.name, 'Assioma');
    expect(back.comparisons[power]!.pairedMainAvg, 210);
    expect(back.comparisons[power]!.pairedCompareAvg, 200);
    expect(back.chart!.comparePower, summary.chart!.comparePower);
    // An export update keeps it.
    expect(back.copyWith(fitExported: true).comparisons[power]!.avg, 267);
  });

  test('heart rate and cadence are compared the same way, each in its own chart series', () {
    final samples = [
      for (var i = 0; i < 10; i++) s(i, h: 150, h2: i == 0 ? 0 : 147, c: 90, c2: 88),
    ];
    final summary = WorkoutSummary.fromSamples(
      samples,
      startedAt: start,
      activeDuration: const Duration(seconds: 10),
      compareNames: {heartRate: 'Apple Watch', cadence: 'Garmin Cadence'},
      compareMainNames: {heartRate: 'HRM-Pro'},
    );
    final h = summary.comparisons[heartRate]!;
    expect(h.pairedSeconds, 9, reason: 'a 0 bpm reading is no reading');
    expect(h.pairedMainAvg, 150);
    expect(h.pairedCompareAvg, 147);
    expect(h.mainName, 'HRM-Pro');
    expect(summary.comparisons[cadence]!.pairedCompareAvg, 88);
    expect(summary.chart!.hasCompare(heartRate), isTrue);
    expect(summary.chart!.hasCompare(cadence), isTrue);

    final back = WorkoutSummary.fromJson(summary.toJson());
    expect(back.comparisons[heartRate]!.mainName, 'HRM-Pro');
    expect(back.comparisons[cadence]!.name, 'Garmin Cadence');
    expect(back.chart!.compareHeartRate, summary.chart!.compareHeartRate);
    expect(back.chart!.compareCadence, summary.chart!.compareCadence);
  });

  test('a sidecar from an early 8.1 build still reads its power comparison', () {
    final summary = WorkoutSummary.fromSamples(
      [s(0, p: 200), s(1, p: 210)],
      startedAt: start,
      activeDuration: const Duration(seconds: 2),
    );
    final json = summary.toJson()
      ..['powerComparison'] = {
        'name': 'Assioma',
        'avgW': 205,
        'maxW': 300,
        'pairedSeconds': 60,
        'pairedMainAvgW': 210,
        'pairedCompareAvgW': 200,
      };
    final c = WorkoutSummary.fromJson(json).comparisons[power]!;
    expect(c.name, 'Assioma');
    expect(c.avg, 205);
    expect(c.pairedMainAvg, 210);
    expect(c.differencePct, closeTo(5.0, 0.001));
  });

  test('without a single paired second there is no difference to tell', () {
    final summary = WorkoutSummary.fromSamples(
      [s(0, p: 200), s(1, p2: 190)],
      startedAt: start,
      activeDuration: const Duration(seconds: 2),
    );
    expect(summary.comparisons[power]!.pairedSeconds, 0);
    expect(summary.comparisons[power]!.differencePct, isNull);
  });

  test('the .fit carries each second sensor as a developer field and reads it back', () {
    final samples = [s(0, p: 200, h: 140), s(1, p: 205, p2: 198, h: 141, h2: 139), s(2, p: 210, p2: 201, c: 90, c2: 89)];
    final summary = WorkoutSummary.fromSamples(
      samples,
      startedAt: start,
      activeDuration: const Duration(seconds: 3),
      compareNames: {power: 'Assioma', heartRate: 'Apple Watch', cadence: 'Garmin'},
    );
    final bytes = FitFileWriter.encode(samples: samples, summary: summary);
    final fit = FitFile.fromBytes(bytes);

    final descriptions = fit.records.map((r) => r.message).whereType<FieldDescriptionMessage>().toList();
    expect(descriptions.map((d) => d.fieldName), ['power2', 'heart_rate2', 'cadence2']);
    expect(descriptions.map((d) => d.units), ['watts', 'bpm', 'rpm']);

    final records = fit.records.where((r) => !r.isDefinition).map((r) => r.message).whereType<RecordMessage>();
    // The main readings stay the record's own fields.
    expect([for (final r in records) r.power], [200, 205, 210]);
    expect([for (final r in records) r.heartRate], [140, 141, null]);

    final back = FitFileReader.decode(Uint8List.fromList(bytes), summary: summary);
    expect([for (final x in back.samples) x.comparePowerW], [null, 198, 201]);
    expect([for (final x in back.samples) x.compareHeartRateBpm], [null, 139, null]);
    expect([for (final x in back.samples) x.compareCadenceRpm], [null, null, 89]);
    expect([for (final x in back.samples) x.powerW], [200, 205, 210]);
    expect(back.compareNames, {power: 'Assioma', heartRate: 'Apple Watch', cadence: 'Garmin'});
  });

  test('only the sensors a ride had get a developer field', () {
    final samples = [s(0, h: 140, h2: 139), s(1, h: 141, h2: 140)];
    final summary = WorkoutSummary.fromSamples(samples, startedAt: start, activeDuration: const Duration(seconds: 2));
    final fit = FitFile.fromBytes(FitFileWriter.encode(samples: samples, summary: summary));
    expect(fit.records.map((r) => r.message).whereType<FieldDescriptionMessage>().map((d) => d.fieldName), [
      'heart_rate2',
    ]);
  });

  test('a ride without a second sensor writes no developer field', () {
    final samples = [s(0, p: 200), s(1, p: 205)];
    final summary = WorkoutSummary.fromSamples(samples, startedAt: start, activeDuration: const Duration(seconds: 2));
    final fit = FitFile.fromBytes(FitFileWriter.encode(samples: samples, summary: summary));
    expect(fit.records.map((r) => r.message).whereType<FieldDescriptionMessage>(), isEmpty);
    expect(fit.records.map((r) => r.message).whereType<DeveloperDataIdMessage>(), isEmpty);
  });
}
