import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

enum OverlayField {
  power,
  cadence,
  ergTarget,
  gearRatio,
  // When enabled, the overlay renders − / + buttons either side of the big
  // primary value (gear in SIM, target watts in ERG). Default off.
  controls,
  // With gears set up "Like my bike": chainring × cog (`50×17`) in place of
  // the gear number. Default off — most riders go by the number.
  bikeGear;

  static OverlayField? fromName(String name) {
    for (final f in values) {
      if (f.name == name) return f;
    }
    return null;
  }
}

/// Snapshot of everything the overlay needs to render. Immutable; comparable
/// via `==` so debouncers can drop unchanged ticks.
class TrainerOverlayState {
  final int gear;
  final int maxGear;
  final double gearRatio;
  final TrainerMode mode;
  final int? powerW;
  final int? cadenceRpm;
  final int? ergTargetW;

  /// The ERG target in % FTP while the rider sets ERG in percent; null in
  /// watts. Shown instead of the watts.
  final int? ergTargetPct;
  final Set<OverlayField> fields;
  final bool frontShiftEnabled;
  final bool frontRingLarge;

  /// Zone mode, while it is on: the pill reads ZONE, and while it holds a
  /// limit the label line counts down to the hand-back.
  final ZoneModeStatus zone;

  /// The gear the trainer shifts by itself (`+3`, `0`, `-2`), while the rider
  /// shifts on the trainer ([trainerGearLabel]); null otherwise. Shown in
  /// place of BikeControl's gear.
  final String? trainerGear;

  /// The gear as on the rider's bike, chainring × cog (`50×17`), while the
  /// gears are the ones "Like my bike" made ([overlayBikeGear]); null
  /// otherwise. Shown in place of the gear number.
  final String? bikeGear;

  const TrainerOverlayState({
    required this.gear,
    required this.maxGear,
    required this.gearRatio,
    required this.mode,
    required this.powerW,
    required this.cadenceRpm,
    required this.ergTargetW,
    this.ergTargetPct,
    required this.fields,
    this.frontShiftEnabled = false,
    this.frontRingLarge = false,
    this.zone = const ZoneModeStatus.off(),
    this.trainerGear,
    this.bikeGear,
  });

  Map<String, dynamic> toJson() => {
    'gear': gear,
    'maxGear': maxGear,
    'gearRatio': gearRatio,
    'mode': mode.name,
    'powerW': powerW,
    'cadenceRpm': cadenceRpm,
    'ergTargetW': ergTargetW,
    if (ergTargetPct != null) 'ergTargetPct': ergTargetPct,
    'fields': fields.map((f) => f.name).toList(),
    'frontShiftEnabled': frontShiftEnabled,
    'frontRingLarge': frontRingLarge,
    'zone': zone.toJson(),
    if (trainerGear != null) 'trainerGear': trainerGear,
    if (bikeGear != null) 'bikeGear': bikeGear,
  };

  /// Permissive parse — silently fills missing/wrong-typed fields with sane
  /// defaults so a malformed cross-isolate message can never crash the
  /// overlay (worst case: stale/empty card).
  factory TrainerOverlayState.fromJson(Map<String, dynamic> json) {
    final modeName = json['mode'];
    final mode = TrainerMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => TrainerMode.simMode,
    );
    final rawFields = json['fields'];
    final fields = rawFields is List
        ? rawFields.whereType<String>().map(OverlayField.fromName).whereType<OverlayField>().toSet()
        : <OverlayField>{};
    return TrainerOverlayState(
      gear: (json['gear'] as num?)?.toInt() ?? 0,
      maxGear: (json['maxGear'] as num?)?.toInt() ?? 0,
      gearRatio: (json['gearRatio'] as num?)?.toDouble() ?? 1.0,
      mode: mode,
      powerW: (json['powerW'] as num?)?.toInt(),
      cadenceRpm: (json['cadenceRpm'] as num?)?.toInt(),
      ergTargetW: (json['ergTargetW'] as num?)?.toInt(),
      ergTargetPct: (json['ergTargetPct'] as num?)?.toInt(),
      fields: fields,
      frontShiftEnabled: (json['frontShiftEnabled'] as bool?) ?? false,
      frontRingLarge: (json['frontRingLarge'] as bool?) ?? false,
      zone: ZoneModeStatus.fromJson(json['zone']),
      trainerGear: json['trainerGear'] is String ? json['trainerGear'] as String : null,
      bikeGear: json['bikeGear'] is String ? json['bikeGear'] as String : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TrainerOverlayState &&
        other.gear == gear &&
        other.maxGear == maxGear &&
        other.gearRatio == gearRatio &&
        other.mode == mode &&
        other.powerW == powerW &&
        other.cadenceRpm == cadenceRpm &&
        other.ergTargetW == ergTargetW &&
        other.ergTargetPct == ergTargetPct &&
        other.frontShiftEnabled == frontShiftEnabled &&
        other.frontRingLarge == frontRingLarge &&
        other.zone == zone &&
        other.trainerGear == trainerGear &&
        other.bikeGear == bikeGear &&
        _setEquals(other.fields, fields);
  }

  @override
  int get hashCode => Object.hash(
    gear,
    maxGear,
    gearRatio,
    mode,
    powerW,
    cadenceRpm,
    ergTargetW,
    ergTargetPct,
    Object.hashAllUnordered(fields),
    frontShiftEnabled,
    frontRingLarge,
    zone,
    trainerGear,
    bikeGear,
  );

  static bool _setEquals(Set<OverlayField> a, Set<OverlayField> b) {
    if (a.length != b.length) return false;
    for (final v in a) {
      if (!b.contains(v)) return false;
    }
    return true;
  }
}

/// The trainer's own gear for [TrainerOverlayState.trainerGear]: set while the
/// rider rides the trainer's own gears
/// ([FitnessBikeDefinition.shownTrainerOwnGear]).
String? trainerGearLabel(FitnessBikeDefinition def) => def.shownTrainerOwnGear?.label;

/// Whether [def] still rides the gears "Like my bike" made from
/// [drivetrain] ([BikeDrivetrain.ridesOn]): only then does a chainring × cog
/// name the gear the rider is in.
bool ridesOnBikeDrivetrain(FitnessBikeDefinition def, BikeDrivetrain? drivetrain) =>
    drivetrain != null &&
    drivetrain.ridesOn(
      gearRatios: def.gearRatios.value,
      frontShiftEnabled: def.frontShiftEnabled,
      smallChainringTeeth: def.smallChainringTeeth,
      largeChainringTeeth: def.largeChainringTeeth,
    );

/// [TrainerOverlayState.bikeGear] for [def] riding the gears [drivetrain]
/// made: null without one, once the gears or the front derailleur were
/// changed since ([BikeDrivetrain.ridesOn]), or unless the rider switched
/// [OverlayField.bikeGear] on in [fields].
String? bikeGearLabel(FitnessBikeDefinition def, BikeDrivetrain? drivetrain, {required Set<OverlayField> fields}) {
  if (drivetrain == null || !fields.contains(OverlayField.bikeGear)) return null;
  if (!ridesOnBikeDrivetrain(def, drivetrain)) return null;
  return drivetrain.gearLabel(gear: def.currentGear.value, largeRing: def.frontRing.value == FrontRing.large);
}

/// Serialize overlay state to the map shape consumed by the iOS Live Activity
/// (via the live_activities plugin's App Group UserDefaults) AND by the PiP
/// channel. Omits null optional metrics: the Live Activity path routes through
/// NSUserDefaults which crashes on null values, and Swift's optional `Int?`
/// fields decode missing keys as nil either way.
///
/// Zone mode rides along as flat keys (the Live Activity reads App Group
/// keys one by one): `zonePhase` (`off` while it is off), `zoneEdge` and
/// `zoneRemainingS` (empty / 0 unless it holds a limit), and [zoneLabel] /
/// [zoneBackLabel] so the native side shows the rider's language.
Map<String, dynamic> overlayStateToActivityMap(
  TrainerOverlayState s, {
  String zoneLabel = 'ZONE',
  String zoneBackLabel = 'Back to SIM',
}) {
  final m = <String, dynamic>{
    'gear': s.gear,
    'maxGear': s.maxGear,
    'mode': s.mode == TrainerMode.ergMode ? 'erg' : 'sim',
    'showPower': s.fields.contains(OverlayField.power),
    'showCadence': s.fields.contains(OverlayField.cadence),
    'showErgTarget': s.fields.contains(OverlayField.ergTarget),
    'showGearRatio': s.fields.contains(OverlayField.gearRatio),
    'showControls': s.fields.contains(OverlayField.controls),
    'gearRatio': s.gearRatio,
    'frontShiftEnabled': s.frontShiftEnabled,
    'frontRingLarge': s.frontRingLarge,
  };
  if (s.powerW != null) m['powerW'] = s.powerW;
  if (s.cadenceRpm != null) m['cadenceRpm'] = s.cadenceRpm;
  if (s.ergTargetW != null) m['ergTargetW'] = s.ergTargetW;
  // Always written (-1 = watts): a Live Activity keeps a key it isn't given.
  m['ergTargetPct'] = s.ergTargetPct ?? -1;
  // Always all of them: a Live Activity update only writes the keys it is
  // given, so a key left out would keep its last value after Zone mode ends.
  final zone = s.zone;
  m['zonePhase'] = zone.phase.name;
  m['zoneEdge'] = zone.edge?.name ?? '';
  m['zoneRemainingS'] = zone.remaining?.inSeconds ?? 0;
  m['zoneLabel'] = zoneLabel;
  m['zoneBackLabel'] = zoneBackLabel;
  // Always written ('' = none), for the same reason.
  m['bikeGear'] = s.bikeGear ?? '';
  return m;
}
