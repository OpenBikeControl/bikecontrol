import 'package:bike_control/services/rides/ride_zones.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// A range that cannot be held (floor over the ceiling, or closer to it than
/// the least gap) is never enforced, and the settings never save one.
void main() {
  group('resolve', () {
    test('an inverted watt range is no range', () {
      const c = ZoneModeConfig(floorOn: true, ceilingOn: true, floorW: 260, ceilingW: 200);
      expect(c.resolve(ftpWatts: null), isNull);
    });

    test('a watt range narrower than the least gap is no range', () {
      const c = ZoneModeConfig(floorOn: true, ceilingOn: true, floorW: 200, ceilingW: 205);
      expect(c.resolve(ftpWatts: null), isNull);
    });

    test('an inverted percent range is no range', () {
      const c = ZoneModeConfig(unit: ZoneUnit.ftpPercent, floorOn: true, ceilingOn: true, floorPct: 90, ceilingPct: 70);
      expect(c.resolve(ftpWatts: 250), isNull);
    });

    test('a percent range narrower than the least gap is no range', () {
      const c = ZoneModeConfig(unit: ZoneUnit.ftpPercent, floorOn: true, ceilingOn: true, floorPct: 70, ceilingPct: 72);
      expect(c.resolve(ftpWatts: 250), isNull);
    });

    test('one limit alone is never inverted, whatever the other holds', () {
      const c = ZoneModeConfig(floorOn: true, ceilingOn: false, floorW: 260, ceilingW: 200);
      expect(c.resolve(ftpWatts: null), const ZoneRange(floorW: 260));
    });

    test('a sound range still resolves', () {
      const c = ZoneModeConfig(floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 250);
      expect(c.resolve(ftpWatts: null), const ZoneRange(floorW: 150, ceilingW: 250));
      const z = ZoneModeConfig(unit: ZoneUnit.zone, zone: PowerZone.tempo);
      expect(z.resolve(ftpWatts: 250), isNotNull);
    });

    test('a zone that rounds to nothing at a tiny FTP is no range', () {
      const z = ZoneModeConfig(unit: ZoneUnit.zone, zone: PowerZone.endurance);
      expect(z.resolve(ftpWatts: 1), isNull);
    });
  });

  group('turning a limit on', () {
    test('the floor moves under a ceiling that was lowered past it while it was off', () {
      const c = ZoneModeConfig(floorOn: false, ceilingOn: true, floorW: 200, ceilingW: 150, floorPct: 80, ceilingPct: 60);
      final next = c.toggleFloor();
      expect(next.floorOn, isTrue);
      expect(next.floorW, 150 - ZoneModeConfig.minGapW);
      expect(next.ceilingW, 150);
      expect(next.floorPct, 60 - ZoneModeConfig.minGapPct);
      expect(next.resolve(ftpWatts: null), isNotNull);
    });

    test('the ceiling moves over a floor that was raised past it while it was off', () {
      const c = ZoneModeConfig(floorOn: true, ceilingOn: false, floorW: 300, ceilingW: 250, floorPct: 90, ceilingPct: 75);
      final next = c.toggleCeiling();
      expect(next.ceilingOn, isTrue);
      expect(next.ceilingW, 300 + ZoneModeConfig.minGapW);
      expect(next.floorW, 300);
      expect(next.ceilingPct, 90 + ZoneModeConfig.minGapPct);
      expect(next.copyWith(unit: ZoneUnit.ftpPercent).resolve(ftpWatts: 250), isNotNull);
    });

    test('at the edge of the range the other limit makes room', () {
      final min = ZoneModeConfig.wattRange.min;
      final c = ZoneModeConfig(floorOn: false, ceilingOn: true, floorW: 200, ceilingW: min);
      final next = c.toggleFloor();
      expect(next.floorW, min);
      expect(next.ceilingW, min + ZoneModeConfig.minGapW);
    });

    test('a range that already fits is left as it is', () {
      const c = ZoneModeConfig(floorOn: false, ceilingOn: true, floorW: 150, ceilingW: 250);
      expect(c.toggleFloor(), c.copyWith(floorOn: true));
      expect(c.toggleCeiling(), c.copyWith(ceilingOn: false));
    });
  });
}
