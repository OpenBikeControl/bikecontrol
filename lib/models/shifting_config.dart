import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/utils/ble_device_ids.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

class ShiftingConfig {
  static const double bikeWeightDefaultKg = 10.0;
  static const double bikeWeightMinKg = 1.0;
  static const double bikeWeightMaxKg = 50.0;
  static const double riderWeightDefaultKg = 75.0;
  static const double riderWeightMinKg = 20.0;
  static const double riderWeightMaxKg = 200.0;
  static const VirtualShiftingMode modeDefault = VirtualShiftingMode.targetPower;
  static const int maxGearMin = 1;
  static const int maxGearMax = 30;
  static const int maxGearDefault = 24;
  static const int _gearRatiosMaxLength = 30;
  static const double chainringTeethMin = FitnessBikeDefinition.minChainringTeeth;
  static const double chainringTeethMax = FitnessBikeDefinition.maxChainringTeeth;
  static const double smallChainringDefault = 34;
  static const double largeChainringDefault = 50;
  static const int realCogTeethMin = 10;
  static const int realCogTeethMax = 36;
  static const double realChainringDefault = 34;
  static const int realCogDefault = 17;

  final String name;
  final String trainerKey;
  final bool isActive;
  final VirtualShiftingMode mode;
  final double bikeWeightKg;
  final double riderWeightKg;
  final bool gradeSmoothing;
  final bool cadenceFilterEnabled;
  final int maxGear;
  final List<double>? gearRatios;
  final bool frontShiftEnabled;
  final double smallChainringTeeth;

  /// The third ring of a 3×; null with two rings.
  final double? middleChainringTeeth;
  final double largeChainringTeeth;

  /// The virtual front derailleur's rings, smallest first.
  List<double> get chainringTeeth => [smallChainringTeeth, ?middleChainringTeeth, largeChainringTeeth];

  /// Where the rider's real chain sits at the trainer: the chainring on the
  /// bike and the cog on the trainer. The physics need the ratio
  /// ([FitnessBikeDefinition.setRealChainRatio]); 34/17 is the 2.0 they
  /// assumed before it could be set.
  final double realChainringTeeth;
  final int realCogTeeth;

  double get realChainRatio => realChainringTeeth / realCogTeeth;

  /// The crank and cassette the "Like my bike" preset last made the gears
  /// from. Kept after the gears are edited: the preset only counts as active
  /// while [gearRatios] still match it ([BikeDrivetrain.matches]).
  final BikeDrivetrain? bikeDrivetrain;

  /// Whether the rider set where the real chain sits, rather than leaving the
  /// default 34/17. A chain they set to another 2:1 (36/18) still counts.
  bool get hasRealChain => realChainringTeeth != realChainringDefault || realCogTeeth != realCogDefault;

  /// How hard virtual shifting rides on this trainer, in percent of the
  /// physics ([FitnessBikeDefinition.setDifficultyPct]); set by the calibrator.
  final int difficultyPct;

  /// Where entering ERG takes its target from ([ErgPowerStepping.ergStartPower]).
  final ErgStartSource ergStartSource;

  /// Watts per ERG −/+ press; one of [ErgPowerStepping.stepChoicesW].
  final int ergStepW;

  /// Whether manual ERG is set and shown in watts or % FTP.
  final ErgUnit ergUnit;

  /// Percent of FTP per ERG −/+ press; one of [ErgPowerStepping.stepChoicesPct].
  final int ergStepPct;

  /// Whether manual ERG (Power Lock) returns to SIM when the rider stops
  /// pedalling ([FitnessBikeDefinition.setPowerLockAutoRelease]).
  final bool powerLockAutoRelease;

  /// Ride the trainer's own gears instead of BikeControl's, on a trainer that
  /// shifts by itself with its own shifter: BikeControl sends the plain grade
  /// and shows the trainer's gear
  /// ([FitnessBikeDefinition.useTrainerOwnGears]). No effect on other trainers.
  /// Null until the rider chooses: then it is on for a trainer that shifts by
  /// itself whatever BikeControl sends
  /// ([FitnessBikeDefinition.trainerShiftsByItself]) and off otherwise.
  final bool? useTrainerGears;

  const ShiftingConfig({
    required this.name,
    required this.trainerKey,
    required this.isActive,
    required this.mode,
    required this.bikeWeightKg,
    required this.riderWeightKg,
    required this.gradeSmoothing,
    this.cadenceFilterEnabled = false,
    this.maxGear = maxGearDefault,
    this.gearRatios,
    this.frontShiftEnabled = false,
    this.smallChainringTeeth = smallChainringDefault,
    this.middleChainringTeeth,
    this.largeChainringTeeth = largeChainringDefault,
    this.realChainringTeeth = realChainringDefault,
    this.realCogTeeth = realCogDefault,
    this.bikeDrivetrain,
    this.difficultyPct = FitnessBikeDefinition.defaultDifficultyPct,
    this.ergStartSource = ErgPowerStepping.defaultStartSource,
    this.ergStepW = ErgPowerStepping.defaultStepW,
    this.ergUnit = ErgUnit.watts,
    this.ergStepPct = ErgPowerStepping.defaultStepPct,
    this.powerLockAutoRelease = true,
    this.useTrainerGears,
  });

  factory ShiftingConfig.defaults({
    required String trainerKey,
    String name = 'Default',
    bool isActive = true,
    int maxGear = maxGearDefault,
  }) {
    return ShiftingConfig(
      name: name,
      trainerKey: trainerKey,
      isActive: isActive,
      mode: modeDefault,
      bikeWeightKg: bikeWeightDefaultKg,
      riderWeightKg: riderWeightDefaultKg,
      gradeSmoothing: true,
      cadenceFilterEnabled: false,
      maxGear: maxGear.clamp(maxGearMin, maxGearMax),
    );
  }

  factory ShiftingConfig.fromJson(Map<String, dynamic> json) {
    final rawMode = json['mode'] as String?;
    final parsedMode = VirtualShiftingMode.values.firstWhere(
      (e) => e.name == rawMode,
      orElse: () => modeDefault,
    );
    final bike = (json['bikeWeightKg'] as num?)?.toDouble() ?? bikeWeightDefaultKg;
    final rider = (json['riderWeightKg'] as num?)?.toDouble() ?? riderWeightDefaultKg;
    final rawMaxGear = (json['maxGear'] as num?)?.toInt() ?? maxGearDefault;
    final rawRatios = json['gearRatios'] as List?;
    // Stored under a new key since the default became "current power": 7.4.0
    // wrote 'ergStartSource' for every saved config, so "lastTarget" there is
    // almost always the old default rather than a choice, and only a rider
    // who picked "current power" is carried over from it.
    final rawErgStart = json['ergStart'] as String? ??
        (json['ergStartSource'] == ErgStartSource.currentPower.name ? ErgStartSource.currentPower.name : null);
    final rawErgStep = (json['ergStepW'] as num?)?.toInt();
    final rawErgStepPct = (json['ergStepPct'] as num?)?.toInt();
    final parsedRatios = rawRatios?.whereType<num>().map((e) => e.toDouble()).toList();
    return ShiftingConfig(
      name: (json['name'] as String?) ?? 'Default',
      // A nameless trainer is keyed by its device id, which older builds
      // stored upper-case (see ble_device_ids.dart).
      trainerKey: canonicalBleDeviceId((json['trainerKey'] as String?) ?? '__unknown__'),
      isActive: (json['isActive'] as bool?) ?? false,
      mode: parsedMode,
      bikeWeightKg: bike.clamp(bikeWeightMinKg, bikeWeightMaxKg),
      riderWeightKg: rider.clamp(riderWeightMinKg, riderWeightMaxKg),
      gradeSmoothing: (json['gradeSmoothing'] as bool?) ?? true,
      cadenceFilterEnabled: (json['cadenceFilterEnabled'] as bool?) ?? false,
      maxGear: rawMaxGear.clamp(maxGearMin, maxGearMax),
      gearRatios: (parsedRatios != null &&
              parsedRatios.isNotEmpty &&
              parsedRatios.length <= _gearRatiosMaxLength)
          ? parsedRatios
          : null,
      frontShiftEnabled: (json['frontShiftEnabled'] as bool?) ?? false,
      smallChainringTeeth:
          ((json['smallChainringTeeth'] as num?)?.toDouble() ?? smallChainringDefault)
              .clamp(chainringTeethMin, chainringTeethMax),
      middleChainringTeeth:
          (json['middleChainringTeeth'] as num?)?.toDouble().clamp(chainringTeethMin, chainringTeethMax),
      largeChainringTeeth:
          ((json['largeChainringTeeth'] as num?)?.toDouble() ?? largeChainringDefault)
              .clamp(chainringTeethMin, chainringTeethMax),
      realChainringTeeth: ((json['realChainringTeeth'] as num?)?.toDouble() ?? realChainringDefault)
          .clamp(chainringTeethMin, chainringTeethMax),
      realCogTeeth: ((json['realCogTeeth'] as num?)?.toInt() ?? realCogDefault).clamp(realCogTeethMin, realCogTeethMax),
      bikeDrivetrain: BikeDrivetrain.fromJson(json['bikeDrivetrain']),
      difficultyPct: ((json['difficultyPct'] as num?)?.toInt() ?? FitnessBikeDefinition.defaultDifficultyPct)
          .clamp(FitnessBikeDefinition.minDifficultyPct, FitnessBikeDefinition.maxDifficultyPct),
      ergStartSource: ErgStartSource.values.firstWhere(
        (e) => e.name == rawErgStart,
        orElse: () => ErgPowerStepping.defaultStartSource,
      ),
      ergStepW: ErgPowerStepping.stepChoicesW.contains(rawErgStep) ? rawErgStep! : ErgPowerStepping.defaultStepW,
      ergUnit: ErgUnit.values.firstWhere((e) => e.name == json['ergUnit'], orElse: () => ErgUnit.watts),
      ergStepPct: ErgPowerStepping.stepChoicesPct.contains(rawErgStepPct)
          ? rawErgStepPct!
          : ErgPowerStepping.defaultStepPct,
      powerLockAutoRelease: (json['powerLockAutoRelease'] as bool?) ?? true,
      // 8.0 saved `useTrainerGears: false` for every rider, chosen or not, so
      // only its true counts as a choice.
      useTrainerGears: (json['trainerGears'] as bool?) ?? (json['useTrainerGears'] == true ? true : null),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'trainerKey': trainerKey,
        'isActive': isActive,
        'mode': mode.name,
        'bikeWeightKg': bikeWeightKg,
        'riderWeightKg': riderWeightKg,
        'gradeSmoothing': gradeSmoothing,
        'cadenceFilterEnabled': cadenceFilterEnabled,
        'maxGear': maxGear,
        if (gearRatios != null) 'gearRatios': gearRatios,
        'frontShiftEnabled': frontShiftEnabled,
        'smallChainringTeeth': smallChainringTeeth,
        if (middleChainringTeeth != null) 'middleChainringTeeth': middleChainringTeeth,
        'largeChainringTeeth': largeChainringTeeth,
        'realChainringTeeth': realChainringTeeth,
        'realCogTeeth': realCogTeeth,
        if (bikeDrivetrain != null) 'bikeDrivetrain': bikeDrivetrain!.toJson(),
        'difficultyPct': difficultyPct,
        'ergStart': ergStartSource.name,
        'ergStepW': ergStepW,
        'ergUnit': ergUnit.name,
        'ergStepPct': ergStepPct,
        'powerLockAutoRelease': powerLockAutoRelease,
        if (useTrainerGears != null) 'trainerGears': useTrainerGears,
      };

  ShiftingConfig copyWith({
    String? name,
    String? trainerKey,
    bool? isActive,
    VirtualShiftingMode? mode,
    double? bikeWeightKg,
    double? riderWeightKg,
    bool? gradeSmoothing,
    bool? cadenceFilterEnabled,
    int? maxGear,
    List<double>? gearRatios,
    bool clearGearRatios = false,
    bool? frontShiftEnabled,
    double? smallChainringTeeth,
    double? middleChainringTeeth,
    bool clearMiddleChainring = false,
    double? largeChainringTeeth,
    double? realChainringTeeth,
    int? realCogTeeth,
    BikeDrivetrain? bikeDrivetrain,
    bool clearBikeDrivetrain = false,
    int? difficultyPct,
    ErgStartSource? ergStartSource,
    int? ergStepW,
    ErgUnit? ergUnit,
    int? ergStepPct,
    bool? powerLockAutoRelease,
    bool? useTrainerGears,
  }) {
    final resolvedMaxGear = maxGear ?? this.maxGear;
    final resolvedRatios = clearGearRatios ? null : (gearRatios ?? this.gearRatios);
    // If the gear count changed and we're left with custom ratios whose
    // length no longer matches, drop them so listeners fall back to the
    // freshly-sized defaults rather than silently overwriting custom ratios
    // in the view layer.
    final ratiosMatchMaxGear = resolvedRatios == null || resolvedRatios.length == resolvedMaxGear;
    return ShiftingConfig(
      name: name ?? this.name,
      trainerKey: trainerKey ?? this.trainerKey,
      isActive: isActive ?? this.isActive,
      mode: mode ?? this.mode,
      bikeWeightKg: bikeWeightKg ?? this.bikeWeightKg,
      riderWeightKg: riderWeightKg ?? this.riderWeightKg,
      gradeSmoothing: gradeSmoothing ?? this.gradeSmoothing,
      cadenceFilterEnabled: cadenceFilterEnabled ?? this.cadenceFilterEnabled,
      maxGear: resolvedMaxGear,
      gearRatios: ratiosMatchMaxGear ? resolvedRatios : null,
      frontShiftEnabled: frontShiftEnabled ?? this.frontShiftEnabled,
      smallChainringTeeth: smallChainringTeeth ?? this.smallChainringTeeth,
      middleChainringTeeth: clearMiddleChainring ? null : (middleChainringTeeth ?? this.middleChainringTeeth),
      largeChainringTeeth: largeChainringTeeth ?? this.largeChainringTeeth,
      realChainringTeeth: realChainringTeeth ?? this.realChainringTeeth,
      realCogTeeth: realCogTeeth ?? this.realCogTeeth,
      bikeDrivetrain: clearBikeDrivetrain ? null : (bikeDrivetrain ?? this.bikeDrivetrain),
      difficultyPct: difficultyPct ?? this.difficultyPct,
      ergStartSource: ergStartSource ?? this.ergStartSource,
      ergStepW: ergStepW ?? this.ergStepW,
      ergUnit: ergUnit ?? this.ergUnit,
      ergStepPct: ergStepPct ?? this.ergStepPct,
      powerLockAutoRelease: powerLockAutoRelease ?? this.powerLockAutoRelease,
      useTrainerGears: useTrainerGears ?? this.useTrainerGears,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShiftingConfig &&
          name == other.name &&
          trainerKey == other.trainerKey &&
          isActive == other.isActive &&
          mode == other.mode &&
          bikeWeightKg == other.bikeWeightKg &&
          riderWeightKg == other.riderWeightKg &&
          gradeSmoothing == other.gradeSmoothing &&
          cadenceFilterEnabled == other.cadenceFilterEnabled &&
          maxGear == other.maxGear &&
          listEquals(gearRatios, other.gearRatios) &&
          frontShiftEnabled == other.frontShiftEnabled &&
          smallChainringTeeth == other.smallChainringTeeth &&
          middleChainringTeeth == other.middleChainringTeeth &&
          largeChainringTeeth == other.largeChainringTeeth &&
          realChainringTeeth == other.realChainringTeeth &&
          realCogTeeth == other.realCogTeeth &&
          bikeDrivetrain == other.bikeDrivetrain &&
          difficultyPct == other.difficultyPct &&
          ergStartSource == other.ergStartSource &&
          ergStepW == other.ergStepW &&
          ergUnit == other.ergUnit &&
          ergStepPct == other.ergStepPct &&
          powerLockAutoRelease == other.powerLockAutoRelease &&
          useTrainerGears == other.useTrainerGears);

  @override
  int get hashCode => Object.hashAll([
        name,
        trainerKey,
        isActive,
        mode,
        bikeWeightKg,
        riderWeightKg,
        gradeSmoothing,
        cadenceFilterEnabled,
        maxGear,
        gearRatios == null ? null : Object.hashAll(gearRatios!),
        frontShiftEnabled,
        smallChainringTeeth,
        middleChainringTeeth,
        largeChainringTeeth,
        realChainringTeeth,
        realCogTeeth,
        bikeDrivetrain,
        difficultyPct,
        ergStartSource,
        ergStepW,
        ergUnit,
        ergStepPct,
        powerLockAutoRelease,
        useTrainerGears,
      ]);
}
