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

/// A second power meter recorded beside the trainer's power, from the
/// recorder through the summary and the .fit back to the ride.
void main() {
  final start = DateTime.utc(2026, 12, 8, 17);

  WorkoutSample s(int sec, {int? p, int? p2}) =>
      WorkoutSample(timestamp: start.add(Duration(seconds: sec)), powerW: p, comparePowerW: p2);

  test('the recorder samples the second meter beside the main power and keeps its name', () {
    fakeAsync((async) {
      final power = ValueNotifier<int?>(200);
      int? second;
      String? name;
      final rec = WorkoutRecorder(nowProvider: () => start.add(async.elapsed));
      rec.start(
        TrainerMetrics(
          powerW: power,
          cadenceRpm: ValueNotifier(null),
          speedKph: ValueNotifier(null),
          heartRateBpm: ValueNotifier(null),
        ).withComparePower(powerW: () => second, name: () => name),
      );
      async.elapse(const Duration(seconds: 1));
      second = 190;
      name = 'Assioma';
      async.elapse(const Duration(seconds: 1));
      // The meter dropped: its name stays with the ride.
      second = null;
      name = null;
      async.elapse(const Duration(seconds: 1));

      final result = rec.stop();
      expect([for (final x in result.samples) x.comparePowerW], [null, 190, null]);
      expect([for (final x in result.samples) x.powerW], [200, 200, 200]);
      expect(result.comparePowerName, 'Assioma');
    });
  });

  test('a ride without a second meter has no comparison', () {
    final summary = WorkoutSummary.fromSamples(
      [s(0, p: 200), s(1, p: 210)],
      startedAt: start,
      activeDuration: const Duration(seconds: 2),
    );
    expect(summary.powerComparison, isNull);
    expect(summary.chart!.hasComparePower, isFalse);
    expect(WorkoutSummary.fromJson(summary.toJson()).powerComparison, isNull);
  });

  test('the comparison averages both meters over the seconds both reported', () {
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
      comparePowerName: 'Assioma',
    );
    final c = summary.powerComparison!;
    expect(c.name, 'Assioma');
    expect(c.avgW, 267); // every second it reported
    expect(c.maxW, 400);
    expect(c.pairedSeconds, 2);
    expect(c.pairedMainAvgW, 210);
    expect(c.pairedCompareAvgW, 200);
    expect(c.differencePct, closeTo(5.0, 0.001)); // main reads 5 % above the meter
    expect(summary.chart!.hasComparePower, isTrue);
    expect(summary.chart!.comparePower.whereType<int>(), isNotEmpty);

    final back = WorkoutSummary.fromJson(summary.toJson());
    expect(back.powerComparison!.name, 'Assioma');
    expect(back.powerComparison!.pairedMainAvgW, 210);
    expect(back.powerComparison!.pairedCompareAvgW, 200);
    expect(back.chart!.comparePower, summary.chart!.comparePower);
    // An export update keeps it.
    expect(back.copyWith(fitExported: true).powerComparison!.avgW, 267);
  });

  test('without a single paired second there is no difference to tell', () {
    final summary = WorkoutSummary.fromSamples(
      [s(0, p: 200), s(1, p2: 190)],
      startedAt: start,
      activeDuration: const Duration(seconds: 2),
    );
    expect(summary.powerComparison!.pairedSeconds, 0);
    expect(summary.powerComparison!.differencePct, isNull);
  });

  test('the .fit carries the second meter as a developer field and reads it back', () {
    final samples = [s(0, p: 200), s(1, p: 205, p2: 198), s(2, p: 210, p2: 201)];
    final summary = WorkoutSummary.fromSamples(
      samples,
      startedAt: start,
      activeDuration: const Duration(seconds: 3),
      comparePowerName: 'Assioma',
    );
    final bytes = FitFileWriter.encode(samples: samples, summary: summary);
    final fit = FitFile.fromBytes(bytes);

    final description = fit.records
        .map((r) => r.message)
        .whereType<FieldDescriptionMessage>()
        .single;
    expect(description.fieldName, 'power2');
    expect(description.units, 'watts');

    final records = fit.records.where((r) => !r.isDefinition).map((r) => r.message).whereType<RecordMessage>();
    // The main power stays the record's own power field.
    expect([for (final r in records) r.power], [200, 205, 210]);

    final back = FitFileReader.decode(Uint8List.fromList(bytes), summary: summary);
    expect([for (final x in back.samples) x.comparePowerW], [null, 198, 201]);
    expect([for (final x in back.samples) x.powerW], [200, 205, 210]);
  });

  test('a ride without a second meter writes no developer field', () {
    final samples = [s(0, p: 200), s(1, p: 205)];
    final summary = WorkoutSummary.fromSamples(samples, startedAt: start, activeDuration: const Duration(seconds: 2));
    final fit = FitFile.fromBytes(FitFileWriter.encode(samples: samples, summary: summary));
    expect(fit.records.map((r) => r.message).whereType<FieldDescriptionMessage>(), isEmpty);
    expect(fit.records.map((r) => r.message).whereType<DeveloperDataIdMessage>(), isEmpty);
  });
}
