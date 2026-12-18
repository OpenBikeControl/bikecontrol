import 'package:bike_control/models/shifting_config.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:intl/intl.dart' show NumberFormat;

/// A tooth count as the rider wrote it: "50", or "62.75" ("62,75") for a
/// chainring that stands for a hub gear.
String formatTeeth(num teeth) => NumberFormat('0.##').format(teeth);

/// The rider's real crank and cassette, which the "Like my bike" gear preset
/// turns into virtual gears.
///
/// The gear ratios are absolute (chainring / cog), the same units as the stock
/// curve: FitnessBikeDefinition derives the virtual speed from cadence × wheel
/// × ratio and compares it with the real chain at the trainer
/// ([ShiftingConfig.realChainRatio]), so the teeth go in unconverted. That
/// virtual wheel is [defaultWheelCircumferenceCm] around; a bike on another
/// one gets its ratios scaled by the difference, which moves it just as far
/// per pedal turn.
class BikeDrivetrain {
  static const int cogTeethMin = 9;
  static const int cogTeethMax = 52;

  /// FitnessBikeDefinition's own wheel (0.7 m across).
  static const double defaultWheelCircumferenceCm = 220;
  static const double wheelCircumferenceMinCm = 80;
  static const double wheelCircumferenceMaxCm = 250;

  /// What FitnessBikeDefinition takes as a gear ratio.
  static const double _ratioMin = 0.1;
  static const double _ratioMax = 10;

  /// One to three rings, largest first. Fractions are fine: a hub gear acts
  /// like a chainring of, say, 62.75 teeth.
  final List<double> chainrings;

  /// Smallest first, no duplicates.
  final List<int> cogs;

  final double wheelCircumferenceCm;

  const BikeDrivetrain._(this.chainrings, this.cogs, this.wheelCircumferenceCm);

  /// A drivetrain from [rings] and [cogs] in any order, or null when it is not
  /// one BikeControl can ride: 1–3 different rings of 20–99 teeth, 1–30
  /// different cogs of 9–52 teeth (one gear per cog), and a wheel 80–250 cm
  /// around.
  static BikeDrivetrain? tryCreate(
    List<num> rings,
    List<int> cogs, {
    double wheelCircumferenceCm = defaultWheelCircumferenceCm,
  }) {
    if (!validRings(rings)) return null;
    if (wheelCircumferenceCm < wheelCircumferenceMinCm || wheelCircumferenceCm > wheelCircumferenceMaxCm) return null;
    final sortedCogs = cogs.toSet().toList()..sort();
    if (sortedCogs.length != cogs.length) return null;
    if (sortedCogs.length < ShiftingConfig.maxGearMin || sortedCogs.length > ShiftingConfig.maxGearMax) return null;
    if (sortedCogs.any((t) => t < cogTeethMin || t > cogTeethMax)) return null;
    final sortedRings = [for (final r in rings) r.toDouble()]..sort((a, b) => b.compareTo(a));
    return BikeDrivetrain._(List.unmodifiable(sortedRings), List.unmodifiable(sortedCogs), wheelCircumferenceCm);
  }

  /// Whether [rings] make a crank: one to three different rings in range.
  static bool validRings(List<num> rings) =>
      rings.isNotEmpty &&
      rings.length <= 3 &&
      rings.toSet().length == rings.length &&
      rings.every((t) => t >= ShiftingConfig.chainringTeethMin && t <= ShiftingConfig.chainringTeethMax);

  /// The cogs in "11-12-13…" or "11, 12, 13" form, sorted and without
  /// duplicates; null when the text holds anything but numbers, a number too
  /// long to be one, or a range ([looksLikeRange]).
  static List<int>? parseCogs(String input) {
    final parts = input.split(RegExp(r'[^0-9]+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return null;
    if (input.replaceAll(RegExp(r'[0-9\s,;/\-–—]'), '').isNotEmpty) return null;
    if (looksLikeRange(input)) return null;
    final cogs = <int>{};
    for (final part in parts) {
      final teeth = int.tryParse(part);
      if (teeth == null) return null;
      cogs.add(teeth);
    }
    return cogs.toList()..sort();
  }

  /// Whether [input] names a cassette by its range — "11-34", the way it is
  /// sold — rather than listing its cogs: two numbers joined by a dash that
  /// are not neighbours. Taken as a list it would be a 2-speed cassette.
  static bool looksLikeRange(String input) {
    final match = RegExp(r'^\s*(\d{1,3})\s*[-–—]\s*(\d{1,3})\s*$').firstMatch(input);
    if (match == null) return false;
    final a = int.parse(match.group(1)!);
    final b = int.parse(match.group(2)!);
    return (a - b).abs() > 1;
  }

  /// Whether the virtual front derailleur has rings to change between.
  bool get hasFrontRings => chainrings.length > 1;

  /// The middle ring of a 3×.
  double? get middleRing => chainrings.length == 3 ? chainrings[1] : null;

  /// The ring [ratios] are computed on: the smallest, which
  /// FitnessBikeDefinition scales up to the ring in use.
  double get baseRing => chainrings.last;

  /// One ratio per cog, easiest (largest cog) first.
  List<double> get ratios => [for (final cog in cogs.reversed) ratioOf(baseRing, cog)];

  /// The virtual gear ratio of [ring] on [cog], with this bike's wheel.
  double ratioOf(double ring, int cog) =>
      (ring / cog * wheelCircumferenceCm / defaultWheelCircumferenceCm).clamp(_ratioMin, _ratioMax);

  /// Writes the gears into [config]: one gear per cog, and for a 2× or
  /// 3× the virtual front derailleur on these rings. A 1× switches it off and
  /// leaves its rings as they were.
  ShiftingConfig applyTo(ShiftingConfig config) => config.copyWith(
        maxGear: cogs.length,
        gearRatios: ratios,
        frontShiftEnabled: hasFrontRings,
        smallChainringTeeth: hasFrontRings ? chainrings.last : null,
        middleChainringTeeth: middleRing,
        clearMiddleChainring: hasFrontRings && middleRing == null,
        largeChainringTeeth: hasFrontRings ? chainrings.first : null,
        bikeDrivetrain: this,
      );

  /// Whether [current] is still the curve this drivetrain made.
  bool matches(List<double> current, {double tol = 0.001}) {
    final own = ratios;
    if (own.length != current.length) return false;
    for (var i = 0; i < own.length; i++) {
      if ((own[i] - current[i]).abs() > tol) return false;
    }
    return true;
  }

  /// Whether the gears ridden are still the ones [applyTo] made: the same
  /// curve ([matches]), and for a 2× or 3× the virtual front
  /// derailleur on on these rings ([chainringTeeth], in any order), for a 1× off. Otherwise a cog and ring from here
  /// would name a gear the rider is not in.
  bool ridesOn({
    required List<double> gearRatios,
    required bool frontShiftEnabled,
    required List<double> chainringTeeth,
  }) {
    if (!matches(gearRatios)) return false;
    if (!hasFrontRings) return !frontShiftEnabled;
    return frontShiftEnabled && listEquals(List.of(chainringTeeth)..sort((a, b) => b.compareTo(a)), chainrings);
  }

  /// Gear [gear] (1 = easiest, the largest cog) as on the bike, chainring ×
  /// cog: "50×17". [frontPosition] counts the rings from 1 at the
  /// smallest. Whole teeth: it is read at a glance. Null for a gear this
  /// drivetrain doesn't have.
  String? gearLabel({required int gear, required int frontPosition}) {
    if (gear < 1 || gear > cogs.length) return null;
    final ring = chainrings[chainrings.length - frontPosition.clamp(1, chainrings.length)];
    return '${ring.round()}×${cogs[cogs.length - gear]}';
  }

  /// "50/34" or "42".
  String get chainringLabel => chainrings.map(formatTeeth).join('/');

  /// "11-34".
  String get cassetteRangeLabel => cogs.length == 1 ? '${cogs.first}' : '${cogs.first}-${cogs.last}';

  Map<String, dynamic> toJson() => {
        'chainrings': chainrings,
        'cogs': cogs,
        if (wheelCircumferenceCm != defaultWheelCircumferenceCm) 'wheelCircumferenceCm': wheelCircumferenceCm,
      };

  static BikeDrivetrain? fromJson(Object? json) {
    if (json is! Map) return null;
    final rings = json['chainrings'];
    final cogs = json['cogs'];
    if (rings is! List || cogs is! List) return null;
    if (rings.any((e) => e is! num) || cogs.any((e) => e is! num)) return null;
    final wheel = json['wheelCircumferenceCm'];
    return tryCreate(
      [for (final r in rings) r as num],
      [for (final c in cogs) (c as num).toInt()],
      wheelCircumferenceCm: wheel is num ? wheel.toDouble() : defaultWheelCircumferenceCm,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BikeDrivetrain &&
      listEquals(chainrings, other.chainrings) &&
      listEquals(cogs, other.cogs) &&
      wheelCircumferenceCm == other.wheelCircumferenceCm;

  @override
  int get hashCode => Object.hash(Object.hashAll(chainrings), Object.hashAll(cogs), wheelCircumferenceCm);

  @override
  String toString() => 'BikeDrivetrain($chainringLabel, ${cogs.join('-')}, $wheelCircumferenceCm cm)';
}
