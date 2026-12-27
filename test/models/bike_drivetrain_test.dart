import 'dart:convert';

import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/pages/proxy_device_details/drivetrain_catalog.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  final base = ShiftingConfig.defaults(trainerKey: 'kickr');

  CassetteOption cassette(String id) => cassettes.firstWhere((c) => c.id == id);

  group('ratios', () {
    test('1× 42 on an 11-speed 11-34: eleven gears, easiest first, no front shift', () {
      final d = BikeDrivetrain.tryCreate([42], cassette('shimano-11-11-34').cogs)!;
      expect(d.hasFrontRings, isFalse);
      expect(d.ratios.length, 11);
      expect(d.ratios.first, closeTo(42 / 34, 1e-9));
      expect(d.ratios.last, closeTo(42 / 11, 1e-9));
      for (var i = 1; i < d.ratios.length; i++) {
        expect(d.ratios[i], greaterThan(d.ratios[i - 1]));
      }

      final cfg = d.applyTo(base.copyWith(smallChainringTeeth: 36, largeChainringTeeth: 52, frontShiftEnabled: true));
      expect(cfg.maxGear, 11);
      expect(cfg.gearRatios, d.ratios);
      expect(cfg.frontShiftEnabled, isFalse);
      // A 1× crank does not touch the virtual front derailleur's rings.
      expect(cfg.smallChainringTeeth, 36);
      expect(cfg.largeChainringTeeth, 52);
      expect(cfg.bikeDrivetrain, d);
    });

    test('2× 50/34 on a 12-speed 11-34: small-ring ratios, the big ring lands on 50/cog', () {
      final cogs = cassette('shimano-12-11-34').cogs;
      final d = BikeDrivetrain.tryCreate([50, 34], cogs)!;
      expect(d.hasFrontRings, isTrue);
      final cfg = d.applyTo(base);
      expect(cfg.maxGear, 12);
      expect(cfg.frontShiftEnabled, isTrue);
      expect(cfg.smallChainringTeeth, 34);
      expect(cfg.largeChainringTeeth, 50);
      final descending = cogs.reversed.toList();
      for (var i = 0; i < 12; i++) {
        expect(cfg.gearRatios![i], closeTo(34 / descending[i], 1e-9));
        // FitnessBikeDefinition's big ring multiplies by large / small.
        expect(cfg.gearRatios![i] * 50 / 34, closeTo(50 / descending[i], 1e-9));
      }
    });

    test('chainrings are accepted in either order', () {
      final a = BikeDrivetrain.tryCreate([34, 50], [11, 12, 13])!;
      expect(a.chainrings, [50, 34]);
      expect(a, BikeDrivetrain.tryCreate([50, 34], [13, 12, 11]));
    });

    test('SRAM 10-33 and Campagnolo 11-29', () {
      final sram = BikeDrivetrain.tryCreate([48, 35], cassette('sram-12-10-33').cogs)!;
      expect(sram.ratios.length, 12);
      expect(sram.ratios.first, closeTo(35 / 33, 1e-9));
      expect(sram.ratios.last, closeTo(35 / 10, 1e-9));
      final campa = BikeDrivetrain.tryCreate([53, 39], cassette('campagnolo-12-11-29').cogs)!;
      expect(campa.ratios.first, closeTo(39 / 29, 1e-9));
      expect(campa.ratios.last, closeTo(39 / 11, 1e-9));
    });
  });

  group('custom cogs', () {
    test('parses any separator, sorts and drops duplicates', () {
      expect(BikeDrivetrain.parseCogs('34-11,12 13 13'), [11, 12, 13, 34]);
      expect(BikeDrivetrain.parseCogs(' 11 – 28 – 12 '), [11, 12, 28]);
    });

    test('a digit run too long for a number is rejected, not thrown', () {
      expect(BikeDrivetrain.parseCogs('11-${'9' * 40}'), isNull);
      expect(BikeDrivetrain.parseCogs('9' * 400), isNull);
    });

    // "11-34" is how a cassette is named, not a list of its cogs: taken
    // literally it made a 2-speed cassette.
    test('a range like 11-34 is not a 2-cog cassette', () {
      expect(BikeDrivetrain.looksLikeRange('11-34'), isTrue);
      expect(BikeDrivetrain.looksLikeRange(' 11 – 34 '), isTrue);
      expect(BikeDrivetrain.looksLikeRange('34-11'), isTrue);
      expect(BikeDrivetrain.parseCogs('11-34'), isNull);
      expect(BikeDrivetrain.parseCogs('11 – 34'), isNull);
    });

    test('two cogs written as a list, or neighbours, are not a range', () {
      expect(BikeDrivetrain.looksLikeRange('11, 34'), isFalse);
      expect(BikeDrivetrain.looksLikeRange('11 34'), isFalse);
      expect(BikeDrivetrain.looksLikeRange('16-17'), isFalse);
      expect(BikeDrivetrain.looksLikeRange('11-12-13'), isFalse);
      expect(BikeDrivetrain.parseCogs('11, 34'), [11, 34]);
    });

    test('nothing usable is null', () {
      expect(BikeDrivetrain.parseCogs(''), isNull);
      expect(BikeDrivetrain.parseCogs('abc'), isNull);
      expect(BikeDrivetrain.parseCogs('11-x-28'), isNull);
    });
  });

  group('three rings, fractions and wheel size', () {
    const cogs = [11, 13, 15, 18, 21, 24, 28];

    test('3×: ratios on the small ring, all three rings in the config', () {
      final d = BikeDrivetrain.tryCreate([39, 50, 30], cogs)!;
      expect(d.chainrings, [50, 39, 30]);
      expect(d.ratios.first, closeTo(30 / 28, 1e-9));
      final cfg = d.applyTo(ShiftingConfig.defaults(trainerKey: 'k'));
      expect(cfg.frontShiftEnabled, isTrue);
      expect(cfg.chainringTeeth, [30, 39, 50]);
      // And back to a 2×: no middle ring stays behind.
      final twoBy = BikeDrivetrain.tryCreate([50, 34], cogs)!.applyTo(cfg);
      expect(twoBy.chainringTeeth, [34, 50]);
      expect(d.gearLabel(gear: 1, frontPosition: 2), '39×28');
    });

    test('a hub gear as a fractional ring', () {
      final d = BikeDrivetrain.tryCreate([62.75], cogs)!;
      expect(d.ratios.last, closeTo(62.75 / 11, 1e-9));
      expect(d.chainringLabel, '62.75');
      expect(d.gearLabel(gear: 7, frontPosition: 1), '63×11', reason: 'whole teeth at a glance');
    });

    test('a smaller wheel makes every gear easier by the same share', () {
      final d = BikeDrivetrain.tryCreate([62.75], [18], wheelCircumferenceCm: 155)!;
      expect(d.ratios.single, closeTo(62.75 / 18 * 155 / 220, 1e-9));
      expect(d, isNot(BikeDrivetrain.tryCreate([62.75], [18])));
      expect(BikeDrivetrain.tryCreate([50], [18], wheelCircumferenceCm: 79), isNull);
      expect(BikeDrivetrain.tryCreate([50], [18], wheelCircumferenceCm: 251), isNull);
    });

    test('all of it survives storage, and a bike saved before has the standard wheel', () {
      final d = BikeDrivetrain.tryCreate([85.21, 62.75, 46.04], cogs, wheelCircumferenceCm: 154.5)!;
      final cfg = d.applyTo(ShiftingConfig.defaults(trainerKey: 'k'));
      final back = ShiftingConfig.fromJson(jsonDecode(jsonEncode(cfg.toJson())) as Map<String, dynamic>);
      expect(back, cfg);
      expect(back.bikeDrivetrain, d);
      expect(
        BikeDrivetrain.fromJson({'chainrings': [50, 34], 'cogs': cogs}),
        BikeDrivetrain.tryCreate([50, 34], cogs),
      );
    });

    test('a ratio the trainer cannot take is capped the way it caps it', () {
      final d = BikeDrivetrain.tryCreate([99], [9], wheelCircumferenceCm: 250)!;
      final def = FitnessBikeDefinition(
        connectedDevice: BleDevice(deviceId: 't', name: 'T'),
        connectedDeviceServices: const [],
        data: ValueNotifier(''),
      )..setMaxGear(1);
      def.setGearRatios(d.ratios);
      expect(d.matches(def.gearRatios.value), isTrue);
    });
  });

  group('limits', () {
    test('1 to 30 cogs', () {
      expect(BikeDrivetrain.tryCreate([42], []), isNull);
      expect(BikeDrivetrain.tryCreate([42], [17]), isNotNull);
      expect(BikeDrivetrain.tryCreate([42], List.generate(30, (i) => 10 + i)), isNotNull);
      expect(BikeDrivetrain.tryCreate([42], List.generate(31, (i) => 10 + i)), isNull);
    });

    test('chainrings 20 to 99 teeth', () {
      expect(BikeDrivetrain.tryCreate([19], [17]), isNull);
      expect(BikeDrivetrain.tryCreate([100], [17]), isNull);
      expect(BikeDrivetrain.tryCreate([20], [17]), isNotNull);
      expect(BikeDrivetrain.tryCreate([99, 20], [17]), isNotNull);
      expect(BikeDrivetrain.tryCreate([100, 34], [17]), isNull);
    });

    test('cogs 9 to 52 teeth', () {
      expect(BikeDrivetrain.tryCreate([42], [8, 17]), isNull);
      expect(BikeDrivetrain.tryCreate([42], [17, 53]), isNull);
      expect(BikeDrivetrain.tryCreate([42], [9, 52]), isNotNull);
    });

    test('the rings are all different, and no more than three', () {
      expect(BikeDrivetrain.tryCreate([34, 34], [17]), isNull);
      expect(BikeDrivetrain.tryCreate([50, 39, 39], [17]), isNull);
      expect(BikeDrivetrain.tryCreate([50, 39, 30], [17]), isNotNull);
      expect(BikeDrivetrain.tryCreate([50, 44, 39, 30], [17]), isNull);
      expect(BikeDrivetrain.tryCreate([], [17]), isNull);
    });
  });

  group('json', () {
    test('round trip through ShiftingConfig', () {
      final d = BikeDrivetrain.tryCreate([50, 34], cassette('shimano-12-11-34').cogs)!;
      final cfg = d.applyTo(base);
      final back = ShiftingConfig.fromJson(cfg.toJson());
      expect(back.bikeDrivetrain, d);
      expect(back, cfg);
    });

    test('without one, and with a broken one, it is null', () {
      expect(ShiftingConfig.fromJson(base.toJson()).bikeDrivetrain, isNull);
      expect(base.toJson().containsKey('bikeDrivetrain'), isFalse);
      final json = base.toJson()..['bikeDrivetrain'] = {'chainrings': [120], 'cogs': [11]};
      expect(ShiftingConfig.fromJson(json).bikeDrivetrain, isNull);
      final junk = base.toJson()..['bikeDrivetrain'] = 'x';
      expect(ShiftingConfig.fromJson(junk).bikeDrivetrain, isNull);
    });

    test('copyWith keeps or clears it', () {
      final cfg = BikeDrivetrain.tryCreate([42], [11, 13, 15])!.applyTo(base);
      expect(cfg.copyWith(gradeSmoothing: false).bikeDrivetrain, cfg.bikeDrivetrain);
      expect(cfg.copyWith(clearBikeDrivetrain: true).bikeDrivetrain, isNull);
    });
  });

  group('matches', () {
    test('the curve it made, and not once a gear was edited', () {
      final d = BikeDrivetrain.tryCreate([50, 34], cassette('shimano-12-11-30').cogs)!;
      final ratios = List<double>.of(d.ratios);
      expect(d.matches(ratios), isTrue);
      ratios[3] += 0.05;
      expect(d.matches(ratios), isFalse);
      expect(d.matches(ratios.sublist(1)), isFalse);
    });
  });

  group('catalog', () {
    test('every entry is valid and has as many cogs as its speeds', () {
      for (final c in cassettes) {
        expect(c.cogs.length, c.speeds, reason: c.id);
        expect(BikeDrivetrain.tryCreate([42], c.cogs), isNotNull, reason: c.id);
        expect(List.of(c.cogs)..sort(), c.cogs, reason: '${c.id} ascending');
        expect(c.cogs.toSet().length, c.cogs.length, reason: '${c.id} unique');
      }
      for (final k in cranksets) {
        expect(BikeDrivetrain.tryCreate(k.chainrings, [17]), isNotNull, reason: k.label);
      }
      expect(cassettes.map((c) => c.id).toSet().length, cassettes.length);
    });
  });

  group('the gear as on the bike', () {
    final cogs = [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30, 34];

    test('gear 1 is the largest cog, the top gear the smallest', () {
      final d = BikeDrivetrain.tryCreate([42], cogs)!;
      expect(d.gearLabel(gear: 1, frontPosition: 1), '42×34');
      expect(d.gearLabel(gear: 7, frontPosition: 1), '42×17');
      expect(d.gearLabel(gear: 12, frontPosition: 2), '42×11');
      expect(d.gearLabel(gear: 0, frontPosition: 1), isNull);
      expect(d.gearLabel(gear: 13, frontPosition: 1), isNull);
    });

    test('a 2× names the ring the chain is on', () {
      final d = BikeDrivetrain.tryCreate([50, 34], cogs)!;
      expect(d.gearLabel(gear: 7, frontPosition: 2), '50×17');
      expect(d.gearLabel(gear: 5, frontPosition: 1), '34×21');
    });

    test('only while the gears are still the ones it made', () {
      final single = BikeDrivetrain.tryCreate([42], cogs)!;
      bool rides(BikeDrivetrain d, List<double> ratios, {bool front = false, List<double> rings = const [34, 50]}) =>
          d.ridesOn(gearRatios: ratios, frontShiftEnabled: front, chainringTeeth: rings);

      expect(rides(single, single.ratios), isTrue);
      // The rider switched the virtual front derailleur on afterwards.
      expect(rides(single, single.ratios, front: true), isFalse);
      // Edited one gear.
      expect(rides(single, [...single.ratios]..[3] = 2.0), isFalse);
      // Other gears altogether.
      expect(rides(single, FitnessBikeDefinition.defaultGearRatiosFor(12)), isFalse);

      final twoBy = BikeDrivetrain.tryCreate([50, 34], cogs)!;
      expect(rides(twoBy, twoBy.ratios, front: true), isTrue);
      expect(rides(twoBy, twoBy.ratios), isFalse);
      expect(rides(twoBy, twoBy.ratios, front: true, rings: [34, 52]), isFalse);

      final threeBy = BikeDrivetrain.tryCreate([50, 39, 30], cogs)!;
      expect(rides(threeBy, threeBy.ratios, front: true, rings: [30, 39, 50]), isTrue);
      expect(rides(threeBy, threeBy.ratios, front: true, rings: [30, 50]), isFalse);
    });
  });
}
