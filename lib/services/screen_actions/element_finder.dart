import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:bike_control/services/screen_actions/screen_frame.dart';

/// Something on a menu page that can be pressed.
class ScreenElement {
  final Rect rect;

  /// Where to press it. A list row only reacts on the button at its end, so
  /// not always the middle.
  final Offset tap;

  ScreenElement(this.rect, {Offset? tap}) : tap = tap ?? rect.center;
}

/// Finds what looks like a button, card or tab on a menu page, so a
/// controller can step through them.
///
/// Knows nothing about particular pages: a page is a plain or softly shaded
/// background, and whatever stands out from it as a filled box can be pressed.
class ElementFinder {
  ElementFinder._();

  /// Colour step between neighbouring pixels that still counts as the same
  /// surface: enough for a soft gradient, too little for a white card on a
  /// light grey page.
  static const int _sameSurface = 3;

  static List<ScreenElement> find(ScreenFrame frame) {
    if (!_isPage(frame)) return const [];
    final regions = _Regions.of(frame);
    final unit = frame.width / 1920;
    final minWidth = 40 * unit, minHeight = 34 * unit;

    final boxes = <_Box>[];
    void add(_Box box) {
      final r = box.rect;
      if (r.width < minWidth || r.height < minHeight) return;
      if (r.width > frame.width * 0.9 && r.height > 110 * unit) return;
      if (r.height > frame.height * 0.8) return;
      if (box.fill < 0.72) return;
      boxes.add(box);
    }

    for (final box in regions.standingOut()) {
      add(box);
    }
    for (final box in regions.surfaces()) {
      add(box);
    }

    // The same box seen twice, as an outline and as a surface.
    boxes.sort((a, b) => b.area.compareTo(a.area));
    final unique = <_Box>[];
    for (final box in boxes) {
      if (!unique.any((o) => _overlap(o.rect, box.rect) > 0.8)) unique.add(box);
    }

    // A box full of buttons is a panel; a low box with one thing in it is a
    // button with an icon.
    final kept = List.of(unique);
    final taps = <_Box, Offset>{};
    for (final box in unique) {
      final inside = kept.where((o) => !identical(o, box) && _within(o.rect, box.rect)).toList();
      if (inside.isEmpty) continue;
      final row = box.rect.height < 130 * unit;
      final parts = _outermost(inside);
      final covered = parts.fold(0.0, (sum, o) => sum + o.rect.width * o.rect.height) / box.area;
      final isPanel = row ? parts.length >= 2 && covered > 0.7 : box.surface && parts.length >= 2;
      if (isPanel) {
        kept.remove(box);
      } else {
        kept.removeWhere(inside.contains);
        final last = parts.reduce((a, b) => a.rect.right >= b.rect.right ? a : b);
        if (row && last.surface && last.rect.center.dx > box.rect.center.dx) taps[box] = last.rect.center;
      }
    }

    final result = <ScreenElement>[];
    for (final box in kept) {
      final tabs = regions.splitTabs(box.rect, unit);
      result.addAll([for (final tab in tabs) ScreenElement(tab, tap: tabs.length == 1 ? taps[box] : null)]);
    }
    return result;
  }

  /// How clearly there is a cross, as on a button that closes a page, in the
  /// middle of [rect]: the difference in brightness, or 0 when there is none.
  static int cross(ScreenFrame frame, Rect rect) {
    if ((rect.width - rect.height).abs() > rect.longestSide * 0.25) return 0;
    final reach = (rect.shortestSide * 0.3).floor();
    if (reach < 4) return 0;
    int light(int x, int y) => (frame.r(x, y) * 3 + frame.g(x, y) * 6 + frame.b(x, y)) ~/ 10;

    final all = <(int, int, int)>[];
    for (var y = (rect.center.dy - reach).round(); y <= rect.center.dy + reach; y++) {
      for (var x = (rect.center.dx - reach).round(); x <= rect.center.dx + reach; x++) {
        if (frame.contains(x, y)) all.add((x, y, light(x, y)));
      }
    }
    final sorted = [for (final p in all) p.$3]..sort();
    final ground = sorted[sorted.length ~/ 2];
    final strongest = max(ground - sorted.first, sorted.last - ground);
    if (strongest < 25) return 0;
    final ink = all.where((p) => (p.$3 - ground).abs() > strongest * 0.5).toList();
    final left = ink.map((p) => p.$1).reduce(min), right = ink.map((p) => p.$1).reduce(max);
    final top = ink.map((p) => p.$2).reduce(min), bottom = ink.map((p) => p.$2).reduce(max);
    final width = right - left + 1, height = bottom - top + 1;
    if (width < 5 || (width - height).abs() > max(1, width * 0.2)) return 0;

    // Along both diagonals all the way to the corners, and nowhere else.
    final cx = (left + right) / 2, cy = (top + bottom) / 2;
    final arms = <(bool, bool)>{};
    var off = 0;
    for (final (x, y, _) in ink) {
      final dx = x - cx, dy = y - cy;
      if ((dx.abs() - dy.abs()).abs() > max(1.5, width * 0.16)) off++;
      if (dx.abs() > width * 0.3 && dy.abs() > height * 0.3) arms.add((dx > 0, dy > 0));
    }
    return arms.length == 4 && off <= ink.length * 0.12 && ink.length < width * height * 0.65 ? strongest : 0;
  }

  /// The clearest cross in [area] that isn't on a button of its own, and
  /// what is around it to tap.
  static Rect? bareCross(ScreenFrame frame, Rect area) {
    final unit = frame.width / 1920;
    final left = max(0, area.left.round()), top = max(0, area.top.round());
    final w = min(frame.width, area.right.round()) - left, h = min(frame.height, area.bottom.round()) - top;
    if (w < 10 || h < 10) return null;
    final light = Int32List(w * h);
    final sum = Int64List((w + 1) * (h + 1));
    for (var y = 0; y < h; y++) {
      var row = 0;
      for (var x = 0; x < w; x++) {
        final fx = left + x, fy = top + y;
        final v = (frame.r(fx, fy) * 3 + frame.g(fx, fy) * 6 + frame.b(fx, fy)) ~/ 10;
        light[y * w + x] = v;
        row += v;
        sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row;
      }
    }
    // Drawn lighter or darker than what is around it.
    final reach = (30 * unit).round();
    final side = Int8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final x0 = max(0, x - reach), x1 = min(w, x + reach + 1), y0 = max(0, y - reach), y1 = min(h, y + reach + 1);
        final around =
            sum[y1 * (w + 1) + x1] - sum[y0 * (w + 1) + x1] - sum[y1 * (w + 1) + x0] + sum[y0 * (w + 1) + x0];
        final off = light[y * w + x] - around ~/ ((x1 - x0) * (y1 - y0));
        side[y * w + x] = off > 30 ? 1 : (off < -30 ? -1 : 0);
      }
    }
    Rect? best;
    var clearest = 0;
    final queue = <int>[];
    for (var start = 0; start < side.length; start++) {
      final kind = side[start];
      if (kind == 0) continue;
      side[start] = 0;
      queue
        ..clear()
        ..add(start);
      var x0 = w, x1 = 0, y0 = h, y1 = 0;
      for (var at = 0; at < queue.length; at++) {
        final i = queue[at], x = i % w, y = i ~/ w;
        x0 = min(x0, x);
        x1 = max(x1, x);
        y0 = min(y0, y);
        y1 = max(y1, y);
        for (var ny = max(0, y - 1); ny <= min(h - 1, y + 1); ny++) {
          for (var nx = max(0, x - 1); nx <= min(w - 1, x + 1); nx++) {
            final n = ny * w + nx;
            if (side[n] != kind) continue;
            side[n] = 0;
            queue.add(n);
          }
        }
      }
      final size = max(x1 - x0, y1 - y0) + 1;
      if (size < 14 * unit || size > 60 * unit) continue;
      final around = Rect.fromCenter(
        center: Offset(left + (x0 + x1 + 1) / 2, top + (y0 + y1 + 1) / 2),
        width: size * 2,
        height: size * 2,
      );
      final clear = cross(frame, around);
      // Fainter ones are on the dimmed page behind a dialog, or scenery.
      if (clear < 70 || clear <= clearest) continue;
      clearest = clear;
      best = around;
    }
    return best;
  }

  /// Whether most of [frame] is plain, rather than a picture of scenery as
  /// shown while something loads.
  static bool _isPage(ScreenFrame frame) {
    final w = frame.width, p = frame.rgba;
    var plain = 0, looked = 0;
    for (var y = 1; y < frame.height; y += 3) {
      for (var x = 1; x < w; x += 3) {
        final i = (y * w + x) * 4;
        looked++;
        if ([i - 4, i - w * 4].every(
          (o) => [0, 1, 2].every((channel) => (p[i + channel] - p[o + channel]).abs() <= _sameSurface),
        )) {
          plain++;
        }
      }
    }
    return plain > looked * 0.6;
  }

  static List<_Box> _outermost(List<_Box> boxes) => [
    for (final b in boxes)
      if (!boxes.any((o) => !identical(o, b) && _within(b.rect, o.rect))) b,
  ];

  static bool _within(Rect inner, Rect outer) {
    final both = inner.intersect(outer);
    if (both.width <= 0 || both.height <= 0) return false;
    return both.width * both.height > 0.85 * inner.width * inner.height;
  }

  static double _overlap(Rect a, Rect b) {
    final both = a.intersect(b);
    if (both.width <= 0 || both.height <= 0) return 0;
    final area = both.width * both.height;
    return area / (a.width * a.height + b.width * b.height - area);
  }

  /// The element a press towards ([dx], [dy]) leads to from [from], or null at
  /// the edge of the page.
  static ScreenElement? next(List<ScreenElement> elements, Rect from, {int dx = 0, int dy = 0}) {
    ScreenElement? best;
    var bestCost = double.infinity;
    for (final element in elements) {
      final to = element.rect;
      if (to == from) continue;
      // How far ahead, edge to edge, and how far off to the side.
      final double ahead, aside, centerAhead;
      if (dx != 0) {
        ahead = dx > 0 ? to.left - from.right : from.left - to.right;
        centerAhead = (to.center.dx - from.center.dx) * dx;
        aside =
            max(0, max(to.top - from.bottom, from.top - to.bottom)) * 3 + (to.center.dy - from.center.dy).abs() * 0.3;
      } else {
        ahead = dy > 0 ? to.top - from.bottom : from.top - to.bottom;
        centerAhead = (to.center.dy - from.center.dy) * dy;
        aside =
            max(0, max(to.left - from.right, from.left - to.right)) * 2 + (to.center.dx - from.center.dx).abs() * 0.3;
      }
      if (centerAhead <= 2 || ahead < -0.5 * min(from.shortestSide, to.shortestSide)) continue;
      final cost = max(0, ahead) + aside;
      if (cost < bestCost) {
        bestCost = cost;
        best = element;
      }
    }
    return best;
  }
}

class _Box {
  final Rect rect;

  /// Share of [rect] that is really covered.
  final double fill;

  /// One plain colour, rather than a picture or several colours.
  final bool surface;

  _Box(this.rect, this.fill, {required this.surface});

  double get area => rect.width * rect.height;
}

/// The frame cut into surfaces of one colour each.
class _Regions {
  final ScreenFrame frame;
  final Int32List label;
  final int count;
  final Int32List area, minX, minY, maxX, maxY;

  _Regions._(this.frame, this.label, this.count)
    : area = Int32List(count),
      minX = Int32List(count)..fillRange(0, count, 1 << 30),
      minY = Int32List(count)..fillRange(0, count, 1 << 30),
      maxX = Int32List(count)..fillRange(0, count, -1),
      maxY = Int32List(count)..fillRange(0, count, -1) {
    final w = frame.width;
    for (var i = 0; i < label.length; i++) {
      final l = label[i];
      final x = i % w, y = i ~/ w;
      area[l]++;
      if (x < minX[l]) minX[l] = x;
      if (x > maxX[l]) maxX[l] = x;
      if (y < minY[l]) minY[l] = y;
      if (y > maxY[l]) maxY[l] = y;
    }
  }

  factory _Regions.of(ScreenFrame frame) {
    final w = frame.width, h = frame.height, p = frame.rgba;
    bool same(int a, int b) {
      a *= 4;
      b *= 4;
      return (p[a] - p[b]).abs() <= ElementFinder._sameSurface &&
          (p[a + 1] - p[b + 1]).abs() <= ElementFinder._sameSurface &&
          (p[a + 2] - p[b + 2]).abs() <= ElementFinder._sameSurface;
    }

    final (label, count) = _connect(w, h, (a, b) => same(a, b));
    return _Regions._(frame, label, count);
  }

  /// Labels the pixels so that neighbours [joined] share a label.
  static (Int32List, int) _connect(int w, int h, bool Function(int a, int b) joined) {
    final parent = Int32List(w * h);
    int root(int i) {
      while (parent[i] != i) {
        parent[i] = parent[parent[i]];
        i = parent[i];
      }
      return i;
    }

    for (var i = 0; i < parent.length; i++) {
      parent[i] = i;
      if (i % w > 0 && joined(i, i - 1)) parent[root(i)] = root(i - 1);
      if (i >= w && joined(i, i - w)) parent[root(i)] = root(i - w);
    }
    final names = Int32List(w * h)..fillRange(0, w * h, -1);
    final label = Int32List(w * h);
    var count = 0;
    for (var i = 0; i < label.length; i++) {
      final r = root(i);
      if (names[r] < 0) names[r] = count++;
      label[i] = names[r];
    }
    return (label, count);
  }

  final Map<int, List<double>> _means = {};

  List<double> _mean(int l) => _means.putIfAbsent(l, () {
    final sum = [0, 0, 0];
    for (var y = minY[l]; y <= maxY[l]; y++) {
      for (var x = minX[l]; x <= maxX[l]; x++) {
        final i = y * frame.width + x;
        if (label[i] != l) continue;
        for (var channel = 0; channel < 3; channel++) {
          sum[channel] += frame.rgba[i * 4 + channel];
        }
      }
    }
    return [for (final s in sum) s / area[l]];
  });

  Rect _rect(int l) => Rect.fromLTRB(minX[l].toDouble(), minY[l].toDouble(), maxX[l] + 1, maxY[l] + 1);

  late final Set<int> _page = () {
    final total = frame.width * frame.height;
    final page = <int>{};
    for (var l = 0; l < count; l++) {
      final edges = [
        minX[l] == 0,
        minY[l] == 0,
        maxX[l] == frame.width - 1,
        maxY[l] == frame.height - 1,
      ].where((e) => e).length;
      if (area[l] > total * 0.015 && edges >= 1) page.add(l);
    }
    // Pages are decorated with large shapes a shade darker or lighter. They
    // belong to the page; a button next to it is a full box.
    bool decoration(int l, int next) {
      if (area[l] < total * 0.002) return false;
      final box = (maxX[l] + 1 - minX[l]) * (maxY[l] + 1 - minY[l]);
      if (area[l] > box * 0.6) return false;
      final a = _mean(l), b = _mean(next);
      return [0, 1, 2].every((channel) => (a[channel] - b[channel]).abs() <= 40);
    }

    // Across the soft edge between two surfaces, which is neither of them.
    const reach = 4;
    final w = frame.width;
    for (var changed = true; changed;) {
      changed = false;
      for (var i = reach * w; i < label.length; i++) {
        if (i % w < reach) continue;
        for (var way = 0; way < 2; way++) {
          final a = label[i], b = label[way == 0 ? i - reach : i - reach * w];
          if (a == b) continue;
          final inA = page.contains(a), inB = page.contains(b);
          if (inA == inB) continue;
          final (outside, inside) = inA ? (b, a) : (a, b);
          if (decoration(outside, inside)) changed = page.add(outside) || changed;
        }
      }
    }
    return page;
  }();

  /// Everything that isn't the page itself, in connected pieces.
  Iterable<_Box> standingOut() {
    if (_page.isEmpty) return const [];
    final w = frame.width, h = frame.height;
    final out = Uint8List(w * h);
    for (var i = 0; i < out.length; i++) {
      out[i] = _page.contains(label[i]) ? 0 : 1;
    }
    final (pieces, n) = _connect(w, h, (a, b) => out[a] == 1 && out[b] == 1);
    final part = Int32List(n), x0 = Int32List(n)..fillRange(0, n, 1 << 30), y0 = Int32List(n)..fillRange(0, n, 1 << 30);
    final x1 = Int32List(n), y1 = Int32List(n);
    for (var i = 0; i < out.length; i++) {
      if (out[i] == 0) continue;
      final l = pieces[i], x = i % w, y = i ~/ w;
      part[l]++;
      if (x < x0[l]) x0[l] = x;
      if (x > x1[l]) x1[l] = x;
      if (y < y0[l]) y0[l] = y;
      if (y > y1[l]) y1[l] = y;
    }
    return [
      for (var l = 0; l < n; l++)
        if (part[l] > 200)
          _Box(
            Rect.fromLTRB(x0[l].toDouble(), y0[l].toDouble(), x1[l] + 1, y1[l] + 1),
            part[l] / ((x1[l] + 1 - x0[l]) * (y1[l] + 1 - y0[l])),
            surface: false,
          ),
    ];
  }

  Iterable<_Box> surfaces() => [
    for (var l = 0; l < count; l++)
      if (area[l] > 200 && !_page.contains(l))
        // Text and icons punch holes into a surface; count them as covered.
        _Box(_rect(l), min(1, area[l] / ((maxX[l] + 1 - minX[l]) * (maxY[l] + 1 - minY[l])) * 1.25), surface: true),
  ];

  /// A bar of tabs is one surface with a label per tab: cuts it halfway
  /// between the labels.
  List<Rect> splitTabs(Rect rect, double unit) {
    if (rect.height > 80 * unit || rect.width < rect.height * 4) return [rect];
    final w = frame.width;
    final votes = <int, int>{};
    for (var y = rect.top.toInt(); y < rect.bottom; y++) {
      for (var x = rect.left.toInt(); x < rect.right; x++) {
        votes.update(label[y * w + x], (v) => v + 1, ifAbsent: () => 1);
      }
    }
    final ground = votes.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final labels = <(int, int)>[];
    final inset = (rect.height * 0.25).toInt();
    final gap = rect.height * 1.1;
    for (var x = rect.left.toInt() + inset; x < rect.right - inset; x++) {
      var ink = false;
      for (var y = rect.top.toInt() + inset; y < rect.bottom - inset && !ink; y++) {
        final l = label[y * w + x];
        // The chosen tab's own colour is ground too.
        ink = l != ground && area[l] < rect.height * rect.height * 0.8;
      }
      if (!ink) continue;
      if (labels.isNotEmpty && x - labels.last.$2 < gap) {
        labels.last = (labels.last.$1, x);
      } else {
        labels.add((x, x));
      }
    }
    // Two marks with a narrow one are a field with its arrow or a button with
    // its icon.
    final narrow = labels.any((l) => l.$2 - l.$1 < rect.height * 1.0);
    if (labels.length < 2 || labels.length == 2 && narrow) return [rect];
    final cuts = [
      rect.left,
      for (var i = 1; i < labels.length; i++) (labels[i - 1].$2 + labels[i].$1) / 2,
      rect.right,
    ];
    return [for (var i = 1; i < cuts.length; i++) Rect.fromLTRB(cuts[i - 1], rect.top, cuts[i], rect.bottom)];
  }
}
