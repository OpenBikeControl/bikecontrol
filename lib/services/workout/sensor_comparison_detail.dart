import 'dart:math' as math;

import '../sensors/sensor_quantity.dart';
import 'workout_sample.dart';

/// A ride's main reading against a second sensor, second by second: the
/// two over time, how far apart they are at each level, and (power) each
/// meter's best efforts. Built from the ride's `.fit` samples for the
/// comparison's own page; [SensorComparison] in the sidecar keeps only the
/// averages.
class SensorComparisonDetail {
  const SensorComparisonDetail({
    required this.quantity,
    required this.stepSeconds,
    required this.main,
    required this.second,
    required this.bands,
    required this.peaks,
  });

  final SensorQuantity quantity;

  /// Both sensors averaged per [stepSeconds] over the seconds both reported;
  /// null where they did not (a pause, a dropout). Same length.
  final int stepSeconds;
  final List<int?> main;
  final List<int?> second;

  /// The difference at each level, lowest first.
  final List<LevelBand> bands;

  /// Each meter's best over [peakDurations] the ride was long enough for;
  /// power only.
  final List<PeakPower> peaks;

  /// TUNABLE. Points across the time chart.
  static const maxPoints = 240;
  static const minStepSeconds = 5;

  /// TUNABLE. Width of a level band: 50 W, 10 bpm, 10 rpm.
  static int bandWidth(SensorQuantity quantity) => quantity == SensorQuantity.power ? 50 : 10;

  /// TUNABLE. A band with less is noise, not a reading.
  static const minBandSeconds = 60;

  static const peakDurations = [5, 60, 300, 1200];

  bool get hasPaired => main.any((v) => v != null);

  static SensorComparisonDetail fromSamples(List<WorkoutSample> samples, SensorQuantity quantity) {
    if (samples.isEmpty) {
      return SensorComparisonDetail(
        quantity: quantity,
        stepSeconds: minStepSeconds,
        main: const [],
        second: const [],
        bands: const [],
        peaks: const [],
      );
    }
    final bandWatts = bandWidth(quantity);
    final t0 = samples.first.timestamp;
    final total = samples.last.timestamp.difference(t0).inSeconds + 1;
    final step = math.max(minStepSeconds, (total / maxPoints).ceil());
    final count = (total / step).ceil();
    final mainSum = List.filled(count, 0), secondSum = List.filled(count, 0), n = List.filled(count, 0);

    final bandMain = <int, int>{}, bandSecond = <int, int>{}, bandN = <int, int>{};
    for (final s in samples) {
      final p = s.main(quantity), p2 = s.compare(quantity);
      if (p == null || p2 == null) continue;
      final i = (s.timestamp.difference(t0).inSeconds ~/ step).clamp(0, count - 1);
      mainSum[i] += p;
      secondSum[i] += p2;
      n[i]++;
      // Coasting, or one sensor reading nothing: no difference to speak of.
      if (p <= 0 || p2 <= 0) continue;
      final band = ((p + p2) / 2 ~/ bandWatts) * bandWatts;
      bandMain[band] = (bandMain[band] ?? 0) + p;
      bandSecond[band] = (bandSecond[band] ?? 0) + p2;
      bandN[band] = (bandN[band] ?? 0) + 1;
    }

    final bands = [
      for (final from in bandN.keys.toList()..sort())
        if (bandN[from]! >= minBandSeconds)
          LevelBand(
            from: from,
            to: from + bandWatts,
            seconds: bandN[from]!,
            mainAvg: (bandMain[from]! / bandN[from]!).round(),
            secondAvg: (bandSecond[from]! / bandN[from]!).round(),
          ),
    ];

    final mainSeries = [for (final s in samples) s.main(quantity)];
    final secondSeries = [for (final s in samples) s.compare(quantity)];
    final peaks = <PeakPower>[
      if (quantity == SensorQuantity.power)
        for (final d in peakDurations)
          if (_best(mainSeries, d) case final m?)
            if (_best(secondSeries, d) case final m2?) PeakPower(seconds: d, mainW: m, secondW: m2),
    ];

    return SensorComparisonDetail(
      quantity: quantity,
      stepSeconds: step,
      main: [for (var i = 0; i < count; i++) n[i] == 0 ? null : (mainSum[i] / n[i]).round()],
      second: [for (var i = 0; i < count; i++) n[i] == 0 ? null : (secondSum[i] / n[i]).round()],
      bands: bands,
      peaks: peaks,
    );
  }

  /// The best average over [seconds] samples in a row, a dropout counting as
  /// 0 W as on a head unit; null when the meter never read or the ride was
  /// shorter.
  static int? _best(List<int?> values, int seconds) {
    if (values.length < seconds || values.every((v) => v == null)) return null;
    var sum = 0;
    for (var i = 0; i < seconds; i++) {
      sum += values[i] ?? 0;
    }
    var best = sum;
    for (var i = seconds; i < values.length; i++) {
      sum += (values[i] ?? 0) - (values[i - seconds] ?? 0);
      if (sum > best) best = sum;
    }
    return (best / seconds).round();
  }
}

/// Seconds both sensors averaged between [from] and [to], and what each read
/// there.
class LevelBand {
  const LevelBand({
    required this.from,
    required this.to,
    required this.seconds,
    required this.mainAvg,
    required this.secondAvg,
  });

  final int from, to, seconds, mainAvg, secondAvg;

  /// How far the main reading is above (+) or below (−) the second sensor.
  double get differencePct => (mainAvg - secondAvg) / secondAvg * 100;
}

/// Each meter's own best over [seconds]; the two can come from different
/// moments of the ride.
class PeakPower {
  const PeakPower({required this.seconds, required this.mainW, required this.secondW});

  final int seconds, mainW, secondW;

  double? get differencePct => secondW == 0 ? null : (mainW - secondW) / secondW * 100;
}
