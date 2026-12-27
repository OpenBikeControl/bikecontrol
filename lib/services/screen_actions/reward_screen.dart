import 'dart:math';
import 'dart:ui';

import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';

/// The page MyWhoosh lays over its menu after a ride or on a new level: "Tap
/// anywhere to close". It closes on a tap beside what it shows, not on it, and
/// has no button of its own.
class RewardScreen {
  /// Radius of the white disc with the level, at the top in the middle, in
  /// frame pixels. A coloured ring runs round it.
  static const double _disc = 48.25 * screenFrameWidth / 960;

  /// The page as one thing to press: the frame goes round the level, the tap
  /// beside everything. Null when [frame] shows another page.
  static ScreenElement? find(ScreenFrame frame) {
    final x = frame.width / 2;
    bool levelAt(int y) =>
        // A quick look first: white at the rim of the disc, left and right.
        _white(frame, x - _disc * 0.9, y) &&
        _white(frame, x + _disc * 0.9, y) &&
        _isLevel(frame, Offset(x, y.toDouble()));

    for (var y = (frame.height * 0.08).round(); y < frame.height * 0.4; y++) {
      if (!levelAt(y)) continue;
      // It passes a few rows early and late: the disc is in their middle.
      var last = y;
      while (levelAt(last + 1)) {
        last++;
      }
      final center = Offset(x, (y + last) / 2);
      final unit = frame.width / 1920;
      return ScreenElement(
        Rect.fromCircle(center: center, radius: _disc * 1.15),
        // Clear of the rewards, and of the menu behind it.
        tap: Offset(400 * unit, frame.height - 80 * unit),
      );
    }
    return null;
  }

  static bool _white(ScreenFrame frame, num x, num y) {
    final px = x.round(), py = y.round();
    return frame.contains(px, py) && frame.whiteness(px, py) > 225;
  }

  /// White all round near its rim, where the level is never written, and
  /// colour all round just outside.
  static bool _isLevel(ScreenFrame frame, Offset center) {
    const looks = 48;
    var white = 0, coloured = 0;
    for (var i = 0; i < looks; i++) {
      final way = Offset.fromDirection(i * 2 * pi / looks);
      if (_white(frame, center.dx + way.dx * _disc * 0.88, center.dy + way.dy * _disc * 0.88)) white++;
      for (final part in [1.04, 1.08, 1.12]) {
        final x = (center.dx + way.dx * _disc * part).round(), y = (center.dy + way.dy * _disc * part).round();
        if (!frame.contains(x, y)) continue;
        final r = frame.r(x, y), g = frame.g(x, y), b = frame.b(x, y);
        if (max(r, max(g, b)) - min(r, min(g, b)) > 60) {
          coloured++;
          break;
        }
      }
    }
    return white >= looks * 0.9 && coloured >= looks * 0.85;
  }
}
