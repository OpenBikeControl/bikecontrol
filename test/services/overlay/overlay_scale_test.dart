// The overlay's size is one factor the rider sets (Settings → Overlay → Size,
// the desktop window's corner, a pinch on Android): everything on the card
// grows with it and the window is the fitted size times it.
import 'package:bike_control/services/overlay/overlay_scale.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('clampOverlayScale', () {
    test('keeps values in range', () {
      expect(clampOverlayScale(1.3), 1.3);
      expect(clampOverlayScale(0.1), kMinOverlayScale);
      expect(clampOverlayScale(9), kMaxOverlayScale);
    });

    test('a value that is not a number falls back to 1.0', () {
      expect(clampOverlayScale(double.nan), 1.0);
      expect(clampOverlayScale(double.infinity), 1.0);
    });
  });

  group('overlayScaleForSize', () {
    const base = Size(200, 60);

    test('dragging both edges in proportion gives that factor', () {
      expect(overlayScaleForSize(base: base, size: const Size(300, 90), current: 1.0), closeTo(1.5, 0.001));
    });

    test('only the width changed: the width decides', () {
      expect(overlayScaleForSize(base: base, size: const Size(400, 60), current: 1.0), closeTo(2.0, 0.001));
    });

    test('only the height changed: the height decides', () {
      expect(overlayScaleForSize(base: base, size: const Size(300, 60), current: 1.5), closeTo(1.0, 0.001));
    });

    test('shrinking works too', () {
      expect(overlayScaleForSize(base: base, size: const Size(160, 48), current: 1.0), closeTo(0.8, 0.001));
    });

    test('is clamped to the range', () {
      expect(overlayScaleForSize(base: base, size: const Size(2000, 600), current: 1.0), kMaxOverlayScale);
      expect(overlayScaleForSize(base: base, size: const Size(20, 6), current: 1.0), kMinOverlayScale);
    });

    test('an empty base keeps the current scale', () {
      expect(overlayScaleForSize(base: Size.zero, size: const Size(300, 90), current: 1.2), 1.2);
    });
  });

  group('scale action (Android overlay → main)', () {
    test('round-trips', () {
      expect(decodeOverlayScaleAction(encodeOverlayScaleAction(1.25)), closeTo(1.25, 0.001));
    });

    test('other actions are not a scale', () {
      expect(decodeOverlayScaleAction('primaryIncrement'), isNull);
      expect(decodeOverlayScaleAction('scale:abc'), isNull);
    });

    test('an out-of-range scale is clamped', () {
      expect(decodeOverlayScaleAction('scale:7'), kMaxOverlayScale);
    });
  });
}
