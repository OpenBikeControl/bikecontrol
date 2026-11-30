import 'dart:math' as math;

import 'package:bike_control/services/rides/ride_zones.dart';

/// How the rider sets Zone mode's range.
enum ZoneUnit {
  /// A floor and a ceiling in watts.
  watts,

  /// A floor and a ceiling in percent of FTP.
  ftpPercent,

  /// One of Coggan's seven power zones; it sets both limits.
  zone;

  static ZoneUnit fromName(String? name) => values.firstWhere((u) => u.name == name, orElse: () => ZoneUnit.watts);

  /// Whether the range needs the rider's FTP to become watts.
  bool get needsFtp => this != ZoneUnit.watts;
}

/// The range in watts that Zone mode holds the rider in. Either limit may
/// be off (null), never both.
class ZoneRange {
  const ZoneRange({this.floorW, this.ceilingW}) : assert(floorW != null || ceilingW != null);

  final int? floorW;
  final int? ceilingW;

  @override
  bool operator ==(Object other) => other is ZoneRange && other.floorW == floorW && other.ceilingW == ceilingW;

  @override
  int get hashCode => Object.hash(floorW, ceilingW);

  @override
  String toString() => 'ZoneRange($floorW–$ceilingW W)';
}

/// The limits of [zone] in percent of FTP: the floor one percent above the
/// zone below's edge (none for Active Recovery), the ceiling the zone's own
/// edge (none for Neuromuscular).
({int? floor, int? ceiling}) powerZonePercents(PowerZone zone) {
  final i = zone.index;
  return (
    floor: i == 0 ? null : PowerZone.values[i - 1].upToPercent! + 1,
    ceiling: zone.upToPercent,
  );
}

/// [zone]'s limits in watts at [ftpWatts]. The ceiling rounds from its
/// percent; the floor is one watt over the zone below's ceiling, so the
/// zones meet without a gap (Z2 140–188 W, Z3 189–225 W at FTP 250).
({int? floor, int? ceiling}) powerZoneWatts(PowerZone zone, int ftpWatts) {
  int at(int percent) => (ftpWatts * percent / 100).round();
  final i = zone.index;
  return (
    floor: i == 0 ? null : at(PowerZone.values[i - 1].upToPercent!) + 1,
    ceiling: zone.upToPercent == null ? null : at(zone.upToPercent!),
  );
}

/// Zone mode's settings. App-wide: a power range belongs to the rider, like
/// FTP, not to a trainer.
///
/// Each unit keeps its own values, so switching W → % FTP → W gives the
/// rider back what they had.
class ZoneModeConfig {
  const ZoneModeConfig({
    this.enabled = false,
    this.unit = ZoneUnit.watts,
    this.floorOn = true,
    this.ceilingOn = false,
    this.floorW = 150,
    this.ceilingW = 250,
    this.floorPct = 56,
    this.ceilingPct = 75,
    this.zone = PowerZone.endurance,
    this.triggerSeconds = defaultTriggerSeconds,
    this.holdSeconds = defaultHoldSeconds,
    this.sound = true,
  });

  static const int defaultTriggerSeconds = 10;
  static const int defaultHoldSeconds = 30;

  /// TUNABLE. What the rider picks from.
  static const List<int> triggerChoices = [5, 10, 15, 20, 30, 60];
  static const List<int> holdChoices = [15, 30, 45, 60, 90, 120];

  /// TUNABLE. The watt and percent steppers.
  static const int wattStep = 5;
  static const int percentStep = 1;
  static const ({int min, int max}) wattRange = (min: 50, max: 1000);
  static const ({int min, int max}) percentRange = (min: 30, max: 200);

  /// The least room between floor and ceiling.
  static const int minGapW = 10;
  static const int minGapPct = 5;

  final bool enabled;
  final ZoneUnit unit;
  final bool floorOn;
  final bool ceilingOn;
  final int floorW;
  final int ceilingW;
  final int floorPct;
  final int ceilingPct;
  final PowerZone zone;
  final int triggerSeconds;
  final int holdSeconds;
  final bool sound;

  /// Whether the floor applies in the current unit. A zone decides both
  /// limits itself (Active Recovery has no floor).
  bool get hasFloor => unit == ZoneUnit.zone ? powerZonePercents(zone).floor != null : floorOn;

  bool get hasCeiling => unit == ZoneUnit.zone ? powerZonePercents(zone).ceiling != null : ceilingOn;

  /// The range in watts, or null when it cannot be worked out: both limits
  /// off, a unit that needs an FTP the rider has not set, or a floor and
  /// ceiling that leave no room between them (inverted, or closer than the
  /// least gap) — such a range is never held.
  ZoneRange? resolve({required int? ftpWatts}) {
    int pct(int percent) => (ftpWatts! * percent / 100).round();
    final bool both = floorOn && ceilingOn;
    switch (unit) {
      case ZoneUnit.watts:
        if (!floorOn && !ceilingOn) return null;
        if (both && ceilingW - floorW < minGapW) return null;
        return ZoneRange(floorW: floorOn ? floorW : null, ceilingW: ceilingOn ? ceilingW : null);
      case ZoneUnit.ftpPercent:
        if (ftpWatts == null || ftpWatts <= 0 || (!floorOn && !ceilingOn)) return null;
        if (both && ceilingPct - floorPct < minGapPct) return null;
        return ZoneRange(floorW: floorOn ? pct(floorPct) : null, ceilingW: ceilingOn ? pct(ceilingPct) : null);
      case ZoneUnit.zone:
        if (ftpWatts == null || ftpWatts <= 0) return null;
        final w = powerZoneWatts(zone, ftpWatts);
        if (w.floor != null && w.ceiling != null && w.floor! >= w.ceiling!) return null;
        return ZoneRange(floorW: w.floor, ceilingW: w.ceiling);
    }
  }

  /// Turns the floor on or off. Turned on beside a ceiling that was lowered
  /// past it meanwhile, it moves under the ceiling (in watts and in percent),
  /// so the settings never hold an inverted range.
  ZoneModeConfig toggleFloor() {
    final next = copyWith(floorOn: !floorOn);
    if (!next.floorOn || !next.ceilingOn) return next;
    final w = _apart(floorW, ceilingW, minGapW, wattRange, moveFloor: true);
    final p = _apart(floorPct, ceilingPct, minGapPct, percentRange, moveFloor: true);
    return next.copyWith(floorW: w.floor, ceilingW: w.ceiling, floorPct: p.floor, ceilingPct: p.ceiling);
  }

  /// Turns the ceiling on or off; turned on, it moves over the floor if need
  /// be, like [toggleFloor].
  ZoneModeConfig toggleCeiling() {
    final next = copyWith(ceilingOn: !ceilingOn);
    if (!next.floorOn || !next.ceilingOn) return next;
    final w = _apart(floorW, ceilingW, minGapW, wattRange, moveFloor: false);
    final p = _apart(floorPct, ceilingPct, minGapPct, percentRange, moveFloor: false);
    return next.copyWith(floorW: w.floor, ceilingW: w.ceiling, floorPct: p.floor, ceilingPct: p.ceiling);
  }

  /// [floor] and [ceiling] at least [gap] apart inside [bounds], moving the
  /// floor (or the ceiling), and the other one only when that hits a bound.
  static ({int floor, int ceiling}) _apart(
    int floor,
    int ceiling,
    int gap,
    ({int min, int max}) bounds, {
    required bool moveFloor,
  }) {
    if (ceiling - floor >= gap) return (floor: floor, ceiling: ceiling);
    if (moveFloor) {
      final f = math.max(bounds.min, ceiling - gap);
      return (floor: f, ceiling: math.max(ceiling, f + gap));
    }
    final c = math.min(bounds.max, floor + gap);
    return (floor: math.min(floor, c - gap), ceiling: c);
  }

  ZoneModeConfig copyWith({
    bool? enabled,
    ZoneUnit? unit,
    bool? floorOn,
    bool? ceilingOn,
    int? floorW,
    int? ceilingW,
    int? floorPct,
    int? ceilingPct,
    PowerZone? zone,
    int? triggerSeconds,
    int? holdSeconds,
    bool? sound,
  }) => ZoneModeConfig(
    enabled: enabled ?? this.enabled,
    unit: unit ?? this.unit,
    floorOn: floorOn ?? this.floorOn,
    ceilingOn: ceilingOn ?? this.ceilingOn,
    floorW: floorW ?? this.floorW,
    ceilingW: ceilingW ?? this.ceilingW,
    floorPct: floorPct ?? this.floorPct,
    ceilingPct: ceilingPct ?? this.ceilingPct,
    zone: zone ?? this.zone,
    triggerSeconds: triggerSeconds ?? this.triggerSeconds,
    holdSeconds: holdSeconds ?? this.holdSeconds,
    sound: sound ?? this.sound,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'unit': unit.name,
    'floorOn': floorOn,
    'ceilingOn': ceilingOn,
    'floorW': floorW,
    'ceilingW': ceilingW,
    'floorPct': floorPct,
    'ceilingPct': ceilingPct,
    'zone': zone.name,
    'triggerSeconds': triggerSeconds,
    'holdSeconds': holdSeconds,
    'sound': sound,
  };

  /// Permissive: anything missing or of the wrong type falls back to the
  /// default, so a stored config from another version never breaks the app.
  factory ZoneModeConfig.fromJson(Map<String, dynamic> json) {
    const d = ZoneModeConfig();
    T read<T>(String key, T fallback) => json[key] is T ? json[key] as T : fallback;
    final zoneName = json['zone'];
    return ZoneModeConfig(
      enabled: read('enabled', d.enabled),
      unit: ZoneUnit.fromName(json['unit'] as String?),
      floorOn: read('floorOn', d.floorOn),
      ceilingOn: read('ceilingOn', d.ceilingOn),
      floorW: read('floorW', d.floorW),
      ceilingW: read('ceilingW', d.ceilingW),
      floorPct: read('floorPct', d.floorPct),
      ceilingPct: read('ceilingPct', d.ceilingPct),
      zone: PowerZone.values.firstWhere((z) => z.name == zoneName, orElse: () => d.zone),
      triggerSeconds: read('triggerSeconds', d.triggerSeconds),
      holdSeconds: read('holdSeconds', d.holdSeconds),
      sound: read('sound', d.sound),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ZoneModeConfig &&
      other.enabled == enabled &&
      other.unit == unit &&
      other.floorOn == floorOn &&
      other.ceilingOn == ceilingOn &&
      other.floorW == floorW &&
      other.ceilingW == ceilingW &&
      other.floorPct == floorPct &&
      other.ceilingPct == ceilingPct &&
      other.zone == zone &&
      other.triggerSeconds == triggerSeconds &&
      other.holdSeconds == holdSeconds &&
      other.sound == sound;

  @override
  int get hashCode => Object.hash(
    enabled,
    unit,
    floorOn,
    ceilingOn,
    floorW,
    ceilingW,
    floorPct,
    ceilingPct,
    zone,
    triggerSeconds,
    holdSeconds,
    sound,
  );
}

/// Zone mode's fixed timings (agreed for 8.0; the rider sets only the
/// trigger and the hold).
abstract final class ZoneModeTiming {
  /// Below this cadence the rider has stopped on purpose: Zone mode pauses.
  static const int pauseCadenceRpm = 20;

  /// After a hand-back, how long before it may step in again.
  static const int graceSeconds = 30;

  /// The window power is averaged over before it is compared to the range.
  static const int smoothingSeconds = 3;
}
