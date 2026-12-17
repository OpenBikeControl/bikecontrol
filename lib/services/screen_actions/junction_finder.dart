import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:bike_control/services/screen_actions/screen_frame.dart';

enum JunctionDirection { left, straight, right }

/// One way to go, offered as an arrow tile at a junction.
class JunctionOption {
  final JunctionDirection direction;

  /// Centre of the tile, in frame pixels.
  final Offset center;

  /// How well the arrow matched, 0..1.
  final double score;

  /// Whether this is the way the rider is heading: its tile is filled blue.
  final bool selected;

  const JunctionOption(this.direction, this.center, this.score, {required this.selected});

  @override
  String toString() => '${direction.name} ${score.toStringAsFixed(2)}${selected ? ' selected' : ''}';
}

/// Finds the arrow tiles MyWhoosh shows ahead of a junction.
///
/// Compares the lower middle of the screen with three arrows drawn here. The
/// tiles move sideways with the length of their labels and up with whatever is
/// open below them, so a band is searched instead of fixed places.
class JunctionFinder {
  JunctionFinder._();

  static const double threshold = 0.7;

  /// Arrow area and search band, in interface units.
  static const double _glyph = 75;
  static const double _reach = 430;
  static const double _bandTop = 70;
  static const double _bandBottom = 420;

  static final Map<int, List<_Template>> _templates = {};

  /// Frame pixels per interface unit on nearly every window size.
  static double nominalScale(ScreenFrame frame) => frame.width / 1920;

  /// The tiles on [frame], left to right. [scale] is the interface size where
  /// it is known (see [RideHud.scale]); otherwise the sizes it comes in are
  /// tried in turn.
  static List<JunctionOption> find(ScreenFrame frame, {double? scale}) {
    if (scale != null) return _find(frame, scale);
    final nominal = nominalScale(frame);
    var best = <JunctionOption>[];
    var bestScore = 0.0;
    for (final factor in const [1.0, 0.91, 0.82, 1.09]) {
      final found = _find(frame, nominal * factor);
      if (found.isEmpty) continue;
      final score = found.fold(0.0, (sum, o) => sum + o.score);
      if (score > bestScore) {
        best = found;
        bestScore = score;
      }
    }
    return best;
  }

  static List<JunctionOption> _find(ScreenFrame frame, double scale) {
    // Looked up at half the frame's resolution first, then settled in full.
    final fine = (_glyph * scale).round();
    final coarse = fine ~/ 2;
    if (coarse < 12) return const [];
    final half = fine / 2;
    final left = max(0, (frame.width / 2 - _reach * scale - half).round());
    final right = min(frame.width, (frame.width / 2 + _reach * scale + half).round());
    // The tiles keep their distance from the bottom of a window taller than
    // the interface is drawn for.
    final middle = max(frame.height / 2, frame.height - 540 * scale);
    final top = max(0, (middle + _bandTop * scale - half).round());
    final bottom = min(frame.height, (middle + _bandBottom * scale + half).round());
    if (right - left < fine + 4 || bottom - top < fine + 4) return const [];

    final full = _Plane.of(frame, left, top, right - left, bottom - top);
    final small = full.halved();
    final fineTemplates = _templatesFor(fine);
    final coarseTemplates = _templatesFor(coarse);

    final hits = <_Hit>[];
    for (var t = 0; t < coarseTemplates.length; t++) {
      final template = coarseTemplates[t];
      for (var y = 0; y <= small.height - coarse; y++) {
        for (var x = 0; x <= small.width - coarse; x++) {
          final score = small.match(template, x, y, floor: 0.5);
          if (score >= 0.5) hits.add(_Hit(t, x, y, score));
        }
      }
    }
    hits.sort((a, b) => b.score.compareTo(a.score));

    final apart = 60 * scale;
    final settled = <_Hit>[];
    final tried = <_Hit>[];
    for (final hit in hits) {
      if (tried.length >= 24) break;
      // Neighbours of a place already settled would end up on it again.
      if (tried.any((o) => o.template == hit.template && (o.x - hit.x).abs() <= 3 && (o.y - hit.y).abs() <= 3)) {
        continue;
      }
      tried.add(hit);
      _Hit? best;
      for (var y = hit.y * 2 - 2; y <= hit.y * 2 + 2; y++) {
        for (var x = hit.x * 2 - 2; x <= hit.x * 2 + 2; x++) {
          if (x < 0 || y < 0 || x + fine > full.width || y + fine > full.height) continue;
          final score = full.match(fineTemplates[hit.template], x, y);
          if (best == null || score > best.score) best = _Hit(hit.template, x, y, score);
        }
      }
      if (best != null && best.score >= threshold) settled.add(best);
    }
    settled.sort((a, b) => b.score.compareTo(a.score));

    final kept = <_Hit>[];
    for (final hit in settled) {
      if (kept.any((o) => (o.x - hit.x).abs() < apart)) continue;
      // The tiles of one junction sit in a row.
      if (kept.isNotEmpty && (kept.first.y - hit.y).abs() > 12 * scale + 2) continue;
      kept.add(hit);
    }
    kept.sort((a, b) => a.x.compareTo(b.x));
    return [
      for (final hit in kept)
        () {
          final center = Offset(left + hit.x + half, top + hit.y + half);
          return JunctionOption(
            JunctionDirection.values[hit.template],
            center,
            hit.score,
            selected: isSelected(frame, center, scale),
          );
        }(),
    ];
  }

  /// Whether the tile at [center] is the chosen one: filled in bright blue.
  static bool isSelected(ScreenFrame frame, Offset center, double scale) {
    final x = (center.dx - 34 * scale).round(), y = (center.dy + 20 * scale).round();
    if (!frame.contains(x, y)) return false;
    final r = frame.r(x, y), g = frame.g(x, y), b = frame.b(x, y);
    return b > 150 && b > g + 75 && b > r + 50;
  }

  static List<_Template> _templatesFor(int size) =>
      _templates.putIfAbsent(size, () => [for (final d in JunctionDirection.values) _Template.draw(d, size)]);
}

class _Hit {
  final int template;
  final int x;
  final int y;
  final double score;
  const _Hit(this.template, this.x, this.y, this.score);
}

/// An arrow as drawn on the tiles, [size] pixels square.
class _Template {
  final int size;
  final Float64List pixels;

  /// Square root of the summed squares around the mean.
  final double spread;

  /// Offsets from the top left corner of pixels well inside the stroke, to
  /// rule out a place before comparing all of it.
  final List<(int, int)> probes;

  _Template._(this.size, this.pixels, this.spread, this.probes);

  factory _Template.draw(JunctionDirection direction, int size) {
    final lines = switch (direction) {
      JunctionDirection.straight => [
        [const Offset(0.5, 0.75), const Offset(0.5, 0.27)],
        [const Offset(0.35, 0.42), const Offset(0.5, 0.27), const Offset(0.65, 0.42)],
      ],
      _ => [
        [
          const Offset(0.73, 0.75),
          const Offset(0.73, 0.58),
          for (var i = 1; i <= 8; i++) _curve(i / 8),
          const Offset(0.25, 0.40),
        ],
        [const Offset(0.38, 0.26), const Offset(0.25, 0.40), const Offset(0.38, 0.54)],
      ],
    };
    final mirror = direction == JunctionDirection.right;
    const halfWidth = 0.065 / 2;
    final pixels = Float64List(size * size);
    final probes = <(int, int)>[];
    var sum = 0.0;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final u = (x + 0.5) / size;
        final p = Offset(mirror ? 1 - u : u, (y + 0.5) / size);
        var distance = double.infinity;
        for (final line in lines) {
          for (var i = 1; i < line.length; i++) {
            distance = min(distance, _distance(p, line[i - 1], line[i]));
          }
        }
        // Smooth edge, one pixel wide.
        final value = ((halfWidth - distance) * size + 0.5).clamp(0.0, 1.0);
        pixels[y * size + x] = value;
        sum += value;
        if (value > 0.9) probes.add((x, y));
      }
    }
    final mean = sum / pixels.length;
    var squares = 0.0;
    for (var i = 0; i < pixels.length; i++) {
      pixels[i] -= mean;
      squares += pixels[i] * pixels[i];
    }
    final step = max(1, probes.length ~/ 10);
    return _Template._(size, pixels, sqrt(squares), [for (var i = 0; i < probes.length; i += step) probes[i]]);
  }

  static Offset _curve(double t) {
    const a = Offset(0.73, 0.58), c = Offset(0.73, 0.40), b = Offset(0.55, 0.40);
    return a * ((1 - t) * (1 - t)) + c * (2 * t * (1 - t)) + b * (t * t);
  }

  static double _distance(Offset p, Offset a, Offset b) {
    final ab = b - a, ap = p - a;
    final t = ((ap.dx * ab.dx + ap.dy * ab.dy) / ab.distanceSquared).clamp(0.0, 1.0);
    return (ap - ab * t).distance;
  }
}

/// A cut-out of the frame's whiteness, with running sums to get the mean and
/// spread of any square at once.
class _Plane {
  final int width;
  final int height;
  final Uint8List pixels;
  final Int64List _sum;
  final Int64List _squares;

  _Plane(this.width, this.height, this.pixels)
    : _sum = Int64List((width + 1) * (height + 1)),
      _squares = Int64List((width + 1) * (height + 1)) {
    for (var y = 0; y < height; y++) {
      var row = 0, rowSquares = 0;
      for (var x = 0; x < width; x++) {
        final v = pixels[y * width + x];
        row += v;
        rowSquares += v * v;
        final i = (y + 1) * (width + 1) + x + 1;
        _sum[i] = _sum[i - width - 1] + row;
        _squares[i] = _squares[i - width - 1] + rowSquares;
      }
    }
  }

  factory _Plane.of(ScreenFrame frame, int left, int top, int width, int height) {
    final pixels = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        pixels[y * width + x] = frame.whiteness(left + x, top + y);
      }
    }
    return _Plane(width, height, pixels);
  }

  _Plane halved() {
    final w = width ~/ 2, h = height ~/ 2;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * 2 * width + x * 2;
        out[y * w + x] = (pixels[i] + pixels[i + 1] + pixels[i + width] + pixels[i + width + 1]) >> 2;
      }
    }
    return _Plane(w, h, out);
  }

  /// How alike [template] and the square at [x],[y] are: 1 is the same up to
  /// brightness and contrast, 0 unrelated. Gives up early, with 0, where the
  /// arrow's own pixels are no brighter than the rest.
  double match(_Template template, int x, int y, {double floor = 0}) {
    final n = template.size;
    final stride = width + 1;
    final a = y * stride + x, b = a + n, c = (y + n) * stride + x, d = c + n;
    final count = n * n;
    final sum = _sum[d] - _sum[b] - _sum[c] + _sum[a];
    final squares = _squares[d] - _squares[b] - _squares[c] + _squares[a];
    final variance = squares - sum * sum / count;
    // Flat: nothing drawn here.
    if (variance < count * 60) return 0;
    if (floor > 0) {
      var probe = 0;
      for (final (px, py) in template.probes) {
        probe += pixels[(y + py) * width + x + px];
      }
      final lift = probe / template.probes.length - sum / count;
      if (lift < sqrt(variance / count)) return 0;
    }
    var cross = 0.0;
    var t = 0;
    for (var row = 0; row < n; row++) {
      var i = (y + row) * width + x;
      for (var column = 0; column < n; column++) {
        cross += pixels[i++] * template.pixels[t++];
      }
    }
    return cross / (sqrt(variance) * template.spread);
  }
}
