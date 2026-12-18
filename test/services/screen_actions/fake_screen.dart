import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:bike_control/services/screen_actions/junction_finder.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';

/// Draws screens like the trainer app's, pixel by pixel.
class Painting {
  final int width = screenFrameWidth;
  final int height;
  final Uint8List rgba;

  Painting({this.height = 600, Color background = const Color(0xFF404A40), int noise = 0})
    : rgba = Uint8List(screenFrameWidth * height * 4) {
    final random = Random(7);
    for (var i = 0; i < rgba.length; i += 4) {
      final n = noise == 0 ? 0 : random.nextInt(noise);
      _put(i, background, n);
    }
  }

  void _put(int i, Color c, [int n = 0]) {
    rgba[i] = ((c.r * 255).round() + n).clamp(0, 255);
    rgba[i + 1] = ((c.g * 255).round() + n).clamp(0, 255);
    rgba[i + 2] = ((c.b * 255).round() + n).clamp(0, 255);
    rgba[i + 3] = 255;
  }

  void fill(Rect rect, Color color) {
    for (var y = max(0, rect.top.round()); y < min(height, rect.bottom.round()); y++) {
      for (var x = max(0, rect.left.round()); x < min(width, rect.right.round()); x++) {
        _put((y * width + x) * 4, color);
      }
    }
  }

  void line(List<Offset> points, double thickness, Color color) {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final steps = ((b - a).distance * 3).ceil();
      for (var s = 0; s <= steps; s++) {
        final p = Offset.lerp(a, b, s / steps)!;
        fill(Rect.fromCenter(center: p, width: thickness, height: thickness), color);
      }
    }
  }

  ScreenFrame frame({Rect window = const Rect.fromLTWH(0, 0, 1920, 1200)}) =>
      ScreenFrame(width: width, height: height, rgba: rgba, window: window);
}

const white = Color(0xFFFFFFFF);
const chosenBlue = Color(0xFF4A3BE0);
const menuBlue = Color(0xFF445ACD);

/// The bottom row of a ride. [scale] is pixels per interface unit.
void paintRide(
  Painting p, {
  double scale = 0.5,
  bool moreOpen = false,
  bool workout = false,
  bool erg = true,
}) {
  final y = p.height - 49 * scale;
  p.fill(Rect.fromCenter(center: Offset(93 * scale, y), width: 145 * scale, height: 52 * scale), menuBlue);
  p.fill(
    Rect.fromCenter(center: Offset(331 * scale, y), width: 52 * scale, height: 52 * scale),
    moreOpen ? const Color(0xFF000000) : const Color(0xFF3A4450),
  );
  if (!moreOpen || !workout) return;
  final middle = p.width / 2;
  const off = Color(0xFF202020);
  p.fill(
    Rect.fromCenter(center: Offset(middle + 230 * scale, y), width: 46 * scale, height: 46 * scale),
    erg ? const Color(0xFF3FB56B) : off,
  );
  p.fill(
    Rect.fromCenter(center: Offset(middle + 284 * scale, y), width: 46 * scale, height: 46 * scale),
    erg ? off : const Color(0xFFF0703A),
  );
}

/// The wheel with the emotes: a thin black ring round its middle. The smiley
/// that opens it is dimmed while it shows.
void paintEmotes(Painting p, {bool open = false, double scale = 0.5}) {
  final smiley = Rect.fromCenter(
    center: Offset(267 * scale, p.height - 49 * scale),
    width: 40 * scale,
    height: 40 * scale,
  );
  p.fill(smiley, open ? const Color(0xFFA0A0A0) : white);
  if (!open) return;
  final center = Offset(p.width / 2, p.height / 2);
  Offset at(int i, double units) => center + Offset.fromDirection(i * pi / 36, units * scale);
  for (final (units, color) in [(190.0, const Color(0xFF5A5A5A)), (160.0, const Color(0xFF101010))]) {
    p.line([for (var i = 0; i <= 72; i++) at(i, units)], 4, color);
  }
}

void paintTile(
  Painting p,
  JunctionDirection direction,
  Offset center, {
  bool chosen = false,
  double scale = 0.5,
}) {
  p.fill(
    Rect.fromCenter(center: center, width: 126 * scale, height: 126 * scale),
    chosen ? chosenBlue : const Color(0xFF55605A),
  );
  final size = 75 * scale;
  Offset at(double x, double y) =>
      center + Offset(((direction == JunctionDirection.right ? 1 - x : x) - 0.5) * size, (y - 0.5) * size);
  final thick = size * 0.065;
  if (direction == JunctionDirection.straight) {
    p.line([at(0.5, 0.75), at(0.5, 0.27)], thick, white);
    p.line([at(0.35, 0.42), at(0.5, 0.27), at(0.65, 0.42)], thick, white);
  } else {
    p.line([at(0.73, 0.75), at(0.73, 0.55), at(0.68, 0.45), at(0.55, 0.4), at(0.25, 0.4)], thick, white);
    p.line([at(0.38, 0.26), at(0.25, 0.4), at(0.38, 0.54)], thick, white);
  }
}

/// The intensity bar under the list of intervals, [level] marks long.
void paintIntensity(Painting p, {double top = 255, int level = 10, double scale = 0.5}) {
  const purple = Color(0xFF443B60);
  final size = 44 * scale, left = 20 * scale, right = 379 * scale;
  p.fill(Rect.fromLTRB(left, top, right + size, top + size), const Color(0xFF26222D));
  for (final x in [left, right]) {
    p.fill(Rect.fromLTWH(x, top, size, size), purple);
    p.fill(Rect.fromCenter(center: Offset(x + size / 2, top + size / 2), width: 8, height: 2), white);
  }
  p.fill(Rect.fromLTWH(60, top + 8, level * 3, 4), white);
}

/// A trainer app made of [paint], which draws its current state.
class FakeScreen implements ScreenDriver {
  ScreenFrame Function() paint;
  void Function(Offset point)? onTap;
  ScreenException? failure;

  final List<Offset> taps = [];
  Rect? frame;
  int looks = 0;

  FakeScreen(this.paint, {this.onTap});

  @override
  Future<ScreenFrame> capture() async {
    looks++;
    if (failure != null) throw failure!;
    return paint();
  }

  bool supported = true;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> hasPermission() async => failure?.problem != ScreenProblem.noPermission;

  @override
  Future<void> requestPermission() async {}

  @override
  Future<void> tap(Offset point) async {
    taps.add(point);
    onTap?.call(point);
  }

  @override
  Future<void> highlight(Rect? rect) async => frame = rect;
}
