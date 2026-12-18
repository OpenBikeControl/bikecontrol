import 'dart:ui';

import 'package:bike_control/services/screen_actions/junction_finder.dart';
import 'package:bike_control/services/screen_actions/ride_hud.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

void main() {
  test('reads all three ways of a junction, and which one is chosen', () {
    final p = Painting(noise: 30);
    paintTile(p, JunctionDirection.left, const Offset(370, 430), chosen: true);
    paintTile(p, JunctionDirection.straight, const Offset(480, 430));
    paintTile(p, JunctionDirection.right, const Offset(590, 430));

    final found = JunctionFinder.find(p.frame());

    expect(found.map((o) => o.direction), [
      JunctionDirection.left,
      JunctionDirection.straight,
      JunctionDirection.right,
    ]);
    expect(found.map((o) => o.selected), [true, false, false]);
    expect((found.last.center - const Offset(590, 430)).distance, lessThan(3));
  });

  test('finds the tiles where a workout pushes them up', () {
    final p = Painting();
    paintTile(p, JunctionDirection.left, const Offset(418, 395));
    paintTile(p, JunctionDirection.right, const Offset(542, 395), chosen: true);

    expect(JunctionFinder.find(p.frame(), scale: 0.5).map((o) => o.direction), [
      JunctionDirection.left,
      JunctionDirection.right,
    ]);
  });

  test('finds the tiles above the full workout panel of a 16:9 window', () {
    final p = Painting(height: 540);
    paintTile(p, JunctionDirection.left, const Offset(418, 343), chosen: true);
    paintTile(p, JunctionDirection.right, const Offset(542, 343));

    expect(JunctionFinder.find(p.frame(), scale: 0.5).map((o) => o.direction), [
      JunctionDirection.left,
      JunctionDirection.right,
    ]);
  });

  test('finds the tiles near the bottom of a tall window', () {
    final p = Painting(height: 864);
    paintTile(p, JunctionDirection.left, const Offset(418, 667), chosen: true);
    paintTile(p, JunctionDirection.right, const Offset(542, 667));

    expect(JunctionFinder.find(p.frame(), scale: 0.5), hasLength(2));
  });

  test('copes with a smaller interface when its size is not known', () {
    final p = Painting();
    paintTile(p, JunctionDirection.left, const Offset(420, 420), scale: 0.43);
    paintTile(p, JunctionDirection.right, const Offset(530, 420), scale: 0.43);

    expect(JunctionFinder.find(p.frame()), hasLength(2));
  });

  test('sees no junction in a plain, a noisy or a striped scene', () {
    expect(JunctionFinder.find(Painting().frame()), isEmpty);
    expect(JunctionFinder.find(Painting(noise: 200).frame()), isEmpty);

    final road = Painting();
    road.line(const [Offset(300, 600), Offset(470, 300)], 6, white);
    road.line(const [Offset(660, 600), Offset(490, 300)], 6, white);
    road.line(const [Offset(480, 600), Offset(480, 300)], 4, white);
    expect(JunctionFinder.find(road.frame()), isEmpty);
  });

  group('RideHud', () {
    test('finds the ride row at its size', () {
      final p = Painting();
      paintRide(p, scale: 0.46);
      final hud = RideHud.find(p.frame())!;
      expect(hud.scale, closeTo(0.46, 0.02));
      expect(hud.moreOpen, isFalse);
      expect(hud.ergOn, isNull);
    });

    test('reads the ERG switch', () {
      for (final erg in [true, false]) {
        final p = Painting();
        paintRide(p, moreOpen: true, workout: true, erg: erg);
        final hud = RideHud.find(p.frame())!;
        expect(hud.moreOpen, isTrue);
        expect(hud.ergOn, erg);
      }
    });

    test('finds the intensity buttons wherever the list of intervals ends', () {
      for (final top in [120.0, 255.0]) {
        final p = Painting(noise: 40);
        paintRide(p);
        paintIntensity(p, top: top);
        final bar = RideHud.find(p.frame())!.intensity!;
        expect((bar.down.center - Offset(21, top + 11)).distance, lessThan(2));
        expect((bar.up.center - Offset(200.5, top + 11)).distance, lessThan(2));
      }
      final p = Painting(noise: 40);
      paintRide(p);
      // Purple scenery, once in the wrong place and once without the signs.
      for (final (x, y) in [(40.0, 120.0), (230.0, 120.0), (10.0, 300.0), (190.0, 300.0)]) {
        p.fill(Rect.fromLTWH(x, y, 22, 22), const Color(0xFF443B60));
      }
      expect(RideHud.find(p.frame())!.intensity, isNull);
    });

    test('is not there on a menu page', () {
      final p = Painting(background: const Color(0xFFF2F3F7));
      p.fill(const Rect.fromLTWH(20, 300, 200, 120), menuBlue);
      expect(RideHud.find(p.frame()), isNull);
    });
  });
}
