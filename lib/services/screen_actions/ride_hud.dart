import 'dart:math';
import 'dart:ui';

import 'package:bike_control/services/screen_actions/screen_frame.dart';

/// Height and width of the blue Menu button, in interface units.
const double _menuButtonHeight = 52;

/// The buttons along the bottom of MyWhoosh's ride screen.
class RideHud {
  final ScreenFrame frame;

  /// The blue Menu button, in the bottom left corner of every ride.
  final Rect menuButton;

  /// Frame pixels per interface unit.
  final double scale;

  RideHud._(this.frame, this.menuButton) : scale = menuButton.height / _menuButtonHeight;

  /// Finds the ride screen's bottom row, or null when no ride is on screen.
  static RideHud? find(ScreenFrame frame) {
    final top = max(0, frame.height - (frame.width * 0.07).round());
    final right = (frame.width * 0.2).round();
    var minX = frame.width, minY = frame.height, maxX = -1, maxY = -1, count = 0;
    final rows = List.filled(frame.height - top, 0);
    for (var y = top; y < frame.height; y++) {
      for (var x = 0; x < right; x++) {
        if (_isMenuBlue(frame.r(x, y), frame.g(x, y), frame.b(x, y))) rows[y - top]++;
      }
    }
    // Rows the button covers; a stray blue pixel must not stretch it.
    final minRun = frame.width * 0.035;
    for (var y = top; y < frame.height; y++) {
      if (rows[y - top] < minRun) continue;
      minY = min(minY, y);
      maxY = max(maxY, y);
    }
    if (maxY < 0) return null;
    final mid = (minY + maxY) ~/ 2;
    for (var x = 0; x < right; x++) {
      for (final y in [mid - 4, mid + 4]) {
        if (!frame.contains(x, y) || !_isMenuBlue(frame.r(x, y), frame.g(x, y), frame.b(x, y))) continue;
        minX = min(minX, x);
        maxX = max(maxX, x);
        count++;
      }
    }
    final rect = Rect.fromLTRB(minX.toDouble(), minY.toDouble(), maxX + 1, maxY + 1);
    if (count < 20 || rect.height < frame.width * 0.016 || rect.height > frame.width * 0.04) return null;
    final ratio = rect.width / rect.height;
    if (ratio < 2 || ratio > 4.2) return null;
    return RideHud._(frame, rect);
  }

  static bool _isMenuBlue(int r, int g, int b) => b > 150 && b > r + 70 && b > g + 70 && (r - g).abs() < 60;

  Offset _fromMenu(double units) => menuButton.center + Offset(units * scale, 0);

  Offset _fromCenter(double units) => Offset(frame.width / 2 + units * scale, menuButton.center.dy);

  /// The three-line button that opens the extra buttons.
  Offset get moreButton => _fromMenu(238);

  /// Whether the extra buttons are open: the three-line button turns into a
  /// cross on solid black.
  bool get moreOpen {
    final p = moreButton - Offset(20 * scale, 20 * scale);
    var sum = 0;
    for (var dy = 0; dy < 2; dy++) {
      for (var dx = 0; dx < 2; dx++) {
        final x = p.dx.round() + dx, y = p.dy.round() + dy;
        if (!frame.contains(x, y)) return false;
        sum += max(frame.r(x, y), max(frame.g(x, y), frame.b(x, y)));
      }
    }
    return sum / 4 < 14;
  }

  /// The ERG switch among the extra buttons: true for on, false for off, null
  /// when there is none (no workout running, or the extra buttons are closed).
  bool? get ergOn {
    if (!moreOpen) return null;
    final on = _average(_fromCenter(230), 12), off = _average(_fromCenter(284), 12);
    if (on.$2 > on.$1 + 40 && on.$2 > on.$3 + 20) return true;
    if (off.$1 > off.$2 + 40 && off.$1 > off.$3 + 60) return false;
    return null;
  }

  Offset get ergOnButton => _fromCenter(230);
  Offset get ergOffButton => _fromCenter(284);

  /// The minus and plus of the intensity bar under the list of intervals, or
  /// null without a workout. Its height on the screen follows the list.
  late final ({Rect down, Rect up})? intensity = _findIntensity();

  ({Rect down, Rect up})? _findIntensity() {
    final size = 44 * scale;
    bool box(int x, int y) {
      if (!frame.contains(x, y)) return false;
      return (frame.r(x, y) - 68).abs() < 16 && (frame.g(x, y) - 59).abs() < 16 && (frame.b(x, y) - 96).abs() < 18;
    }

    final left = (menuButton.left + 6 * scale).round();
    for (var y = (frame.height * 0.08).round(); y < menuButton.top - size; y++) {
      if (!box(left, y) || box(left, y - 1)) continue;
      var bottom = y;
      while (box(left, bottom)) {
        bottom++;
      }
      final height = bottom - y;
      if (height < size * 0.75 || height > size * 1.3) continue;
      // Above the signs on them, which are another colour.
      final row = y + height ~/ 5;
      final runs = <(int, int)>[];
      for (var x = 0; x < frame.width * 0.35; x++) {
        if (!box(x, row)) continue;
        if (runs.isNotEmpty && runs.last.$2 == x) {
          runs.last = (runs.last.$1, x + 1);
        } else {
          runs.add((x, x + 1));
        }
      }
      runs.removeWhere((run) => (run.$2 - run.$1 - height).abs() > height * 0.3);
      if (runs.length < 2) continue;
      // Scenery at dusk has the same purple: it has to be in line with the
      // Menu button, as long as the bar is, and filled but for the signs.
      if ((runs.first.$1 - menuButton.left).abs() > 6 * scale) continue;
      final length = (runs.last.$2 - runs.first.$1) / scale;
      if (length < 360 || length > 440) continue;
      Rect rect((int, int) run) =>
          Rect.fromLTWH(run.$1.toDouble(), y.toDouble(), (run.$2 - run.$1).toDouble(), (run.$2 - run.$1).toDouble());
      bool signed(Rect button) {
        var filled = 0, bright = 0, looked = 0;
        for (var y = button.top.round(); y < button.bottom; y++) {
          for (var x = button.left.round(); x < button.right; x++) {
            if (!frame.contains(x, y)) continue;
            looked++;
            if (box(x, y)) {
              filled++;
            } else if ((Offset(x + 0.5, y + 0.5) - button.center).distance < button.width * 0.3 &&
                min(frame.r(x, y), min(frame.g(x, y), frame.b(x, y))) > 105) {
              bright++;
            }
          }
        }
        return filled > looked * 0.8 && bright >= 4;
      }

      final down = rect(runs.first), up = rect(runs.last);
      if (signed(down) && signed(up)) return (down: down, up: up);
    }
    return null;
  }

  /// The minus and plus beside a power or heart rate target in the bottom
  /// right corner, or null while no target is set.
  late final ({Rect down, Rect up})? target = _findTarget();

  ({Rect down, Rect up})? _findTarget() {
    bool face(int x, int y) {
      if (!frame.contains(x, y)) return false;
      return (frame.r(x, y) - 41).abs() < 10 && (frame.g(x, y) - 49).abs() < 10 && (frame.b(x, y) - 62).abs() < 11;
    }

    final size = 67 * scale;
    final middle = menuButton.center.dy - 19 * scale;
    // Rows clear of the signs, which sit in the middle of the buttons.
    for (final part in [-0.3, 0.3, -0.2, 0.2]) {
      final row = (middle + part * size).round();
      final runs = <(int, int)>[];
      for (var x = (frame.width * 0.6).round(); x < frame.width; x++) {
        if (!face(x, row)) continue;
        if (runs.isNotEmpty && runs.last.$2 == x) {
          runs.last = (runs.last.$1, x + 1);
        } else {
          runs.add((x, x + 1));
        }
      }
      runs.removeWhere((run) => (run.$2 - run.$1 - size).abs() > size * 0.15);
      if (runs.length < 2) continue;
      final minus = runs[runs.length - 2], plus = runs.last;
      final apart = (plus.$1 + plus.$2 - minus.$1 - minus.$2) / 2 / scale;
      if (apart < 285 || apart > 330 || frame.width - plus.$2 > 50 * scale) continue;
      // The gear buttons there otherwise are as wide, but twice as tall.
      Rect? square((int, int) run) {
        final x = run.$1 + (run.$2 - run.$1) ~/ 5;
        var top = row, bottom = row;
        while (face(x, top - 1)) {
          top--;
        }
        while (face(x, bottom)) {
          bottom++;
        }
        final width = run.$2 - run.$1;
        if ((bottom - top - width).abs() > width * 0.2) return null;
        final rect = Rect.fromLTRB(run.$1.toDouble(), top.toDouble(), run.$2.toDouble(), bottom.toDouble());
        var filled = 0, bright = 0, looked = 0;
        for (var y = top; y < bottom; y++) {
          for (var x = run.$1; x < run.$2; x++) {
            looked++;
            if (face(x, y)) {
              filled++;
            } else if ((Offset(x + 0.5, y + 0.5) - rect.center).distance < width * 0.3 && frame.whiteness(x, y) > 150) {
              bright++;
            }
          }
        }
        return filled > looked * 0.75 && bright >= 3 ? rect : null;
      }

      final down = square(minus), up = square(plus);
      if (down != null && up != null) return (down: down, up: up);
    }
    return null;
  }

  /// The value written in [bar], between its minus and plus, as a mask of its
  /// white writing: the scenery shines through, so the pixels alone always
  /// change.
  List<bool> textIn(({Rect down, Rect up}) bar) {
    return [
      for (var y = bar.down.top.round(); y < bar.down.bottom; y++)
        for (var x = bar.down.right.round() + 2; x < bar.up.left - 2; x++)
          min(frame.r(x, y), min(frame.g(x, y), frame.b(x, y))) > 165,
    ];
  }

  /// The smiley that opens the wheel with the emotes.
  Offset get emoteButton => _fromMenu(174);

  Offset _onWheel(double turn, double units) =>
      Offset(frame.width / 2, frame.height / 2) + Offset(sin(turn), -cos(turn)) * units * scale;

  /// Whether the wheel with the emotes is open: the thin black ring around its
  /// middle shows nearly all the way round, and the smiley is dimmed.
  bool get emoteWheelOpen {
    const looks = 72;
    var dark = 0;
    for (var i = 0; i < looks; i++) {
      for (var units = 150.0; units < 172; units += 0.5 / scale) {
        final p = _onWheel(i * 2 * pi / looks, units);
        final x = p.dx.floor(), y = p.dy.floor();
        if (!frame.contains(x, y) || max(frame.r(x, y), max(frame.g(x, y), frame.b(x, y))) >= 45) continue;
        dark++;
        break;
      }
    }
    if (dark < looks * 0.75) return false;
    final half = (14 * scale).round();
    for (var y = emoteButton.dy.round() - half; y <= emoteButton.dy.round() + half; y++) {
      for (var x = emoteButton.dx.round() - half; x <= emoteButton.dx.round() + half; x++) {
        if (frame.contains(x, y) && min(frame.r(x, y), min(frame.g(x, y), frame.b(x, y))) > 215) return false;
      }
    }
    return true;
  }

  /// Where emote [value] is on the open wheel: clockwise from the top.
  Offset emotePoint(int value) => _onWheel((value - 1) * 2 * pi / emoteCount, 214);

  static const int emoteCount = 7;

  bool get inWorkout => ergOn != null;

  /// With the extra buttons open; a workout has more of them, so they sit
  /// closer together.
  Offset get uTurnButton => _fromCenter(inWorkout ? -254 : -114);
  Offset? get skipButton => inWorkout ? _fromCenter(-132) : null;
  Offset? get pauseButton => inWorkout ? _fromCenter(-12) : null;

  (double, double, double) _average(Offset center, double half) {
    final h = max(1, (half * scale).round());
    var r = 0, g = 0, b = 0, n = 0;
    for (var y = center.dy.round() - h; y <= center.dy.round() + h; y++) {
      for (var x = center.dx.round() - h; x <= center.dx.round() + h; x++) {
        if (!frame.contains(x, y)) continue;
        r += frame.r(x, y);
        g += frame.g(x, y);
        b += frame.b(x, y);
        n++;
      }
    }
    return n == 0 ? (0, 0, 0) : (r / n, g / n, b / n);
  }
}
