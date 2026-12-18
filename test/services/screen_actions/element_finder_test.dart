import 'dart:ui';

import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

const page = Color(0xFFF2F3F7);
const dark = Color(0xFF3B4350);
const yellow = Color(0xFFF5C944);

void main() {
  test('finds cards and buttons, white ones too', () {
    final p = Painting(background: page);
    p.fill(const Rect.fromLTWH(40, 180, 300, 150), dark);
    p.fill(const Rect.fromLTWH(360, 180, 150, 150), white);
    p.fill(const Rect.fromLTWH(740, 540, 160, 36), yellow);

    final found = ElementFinder.find(p.frame()).map((e) => e.rect);

    expect(found, hasLength(3));
    for (final wanted in const [Offset(190, 255), Offset(435, 255), Offset(820, 558)]) {
      expect(found.where((r) => r.contains(wanted)), hasLength(1), reason: '$wanted');
    }
  });

  test('cuts a bar into its tabs', () {
    final p = Painting(background: page);
    p.fill(const Rect.fromLTWH(30, 50, 600, 28), const Color(0xFFD5DADF));
    for (var i = 0; i < 4; i++) {
      p.fill(Rect.fromLTWH(80 + i * 150, 59, 50, 10), dark);
    }
    expect(ElementFinder.find(p.frame()), hasLength(4));
  });

  test('presses a list row on the button at its end', () {
    final p = Painting(background: page);
    p.fill(const Rect.fromLTWH(160, 120, 640, 50), white);
    p.fill(const Rect.fromLTWH(660, 128, 130, 34), dark);

    final row = ElementFinder.find(p.frame()).single;

    expect(row.rect.width, greaterThan(600));
    expect((row.tap - const Offset(725, 145)).distance, lessThan(3));
  });

  test('an empty page has nothing to press', () {
    expect(ElementFinder.find(Painting(background: page).frame()), isEmpty);
  });

  test('a picture, as while loading, has nothing to press', () {
    final p = Painting(background: const Color(0xFF305030), noise: 60);
    p.fill(const Rect.fromLTWH(240, 300, 60, 160), yellow);
    p.fill(const Rect.fromLTWH(500, 500, 120, 60), dark);
    expect(ElementFinder.find(p.frame()), isEmpty);
  });

  test('steps to the neighbour in the pressed direction', () {
    final a = ScreenElement(const Rect.fromLTWH(0, 0, 100, 50));
    final b = ScreenElement(const Rect.fromLTWH(120, 0, 100, 50));
    final below = ScreenElement(const Rect.fromLTWH(0, 70, 100, 50));
    final all = [a, b, below];

    expect(ElementFinder.next(all, a.rect, dx: 1), b);
    expect(ElementFinder.next(all, a.rect, dy: 1), below);
    expect(ElementFinder.next(all, b.rect, dy: 1), below);
    expect(ElementFinder.next(all, a.rect, dx: -1), isNull);
    expect(ElementFinder.next(all, a.rect, dy: -1), isNull);
  });
}
