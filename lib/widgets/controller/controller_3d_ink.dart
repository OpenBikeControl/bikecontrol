import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/rendering.dart';

/// Paper, pen and focus colors of the contour drawing.
@immutable
class ControllerInkPalette {
  final Color paper;
  final Color pen;
  final Color accent;

  const ControllerInkPalette._(this.paper, this.pen, this.accent);

  static const light = ControllerInkPalette._(Color(0xFFFFFFFF), Color(0xFF0E1116), Color(0xFF0952F0));
  static const dark = ControllerInkPalette._(Color(0xFF12151B), Color(0xFFECF0F9), Color(0xFF52ADFF));

  static ControllerInkPalette of(bool isDark) => isDark ? dark : light;
}

/// Camera basis and perspective projection shared by the drawing and the pins.
class ControllerCameraFrame {
  final Vec3 eye;
  final Vec3 right;
  final Vec3 up;
  final Vec3 forward;
  final double focal;
  final double cx;
  final double cy;

  static const near = 0.15;

  ControllerCameraFrame._({
    required this.eye,
    required this.right,
    required this.up,
    required this.forward,
    required this.focal,
    required this.cx,
    required this.cy,
  });

  factory ControllerCameraFrame.fromPose(CameraPose pose, Size size, {Offset origin = Offset.zero}) {
    final eye = pose.eye;
    final forward = (pose.target - eye).normalized();
    const worldUp = Vec3(0, 1, 0);
    final right = forward.cross(worldUp).normalized();
    final up = right.cross(forward).normalized();
    // Fill narrow screens in overview without changing the close-up framing.
    final widthFactor = 0.78 + 0.22 * ((pose.dist - 3.2) / 2.35).clamp(0.0, 1.0);
    final focal = math.min(size.width * widthFactor, size.height * 1.36);
    return ControllerCameraFrame._(
      eye: eye,
      right: right,
      up: up,
      forward: forward,
      focal: focal,
      cx: origin.dx + size.width * 0.5,
      cy: origin.dy + size.height * 0.5,
    );
  }

  /// Center the whole silhouette inside a short Ride card, including grips.
  ControllerCameraFrame _fitOverview(Controller3DModel model, Rect area, double amount) {
    final bounds = _projectedBounds(model);
    if (bounds.isEmpty || area.isEmpty) return this;
    final scale = math.min(area.width / bounds.width, area.height / bounds.height);
    final center = Offset(cx, cy);
    final fitted = area.center + (center - bounds.center) * scale;
    final origin = Offset.lerp(center, fitted, amount)!;
    return ControllerCameraFrame._(
      eye: eye,
      right: right,
      up: up,
      forward: forward,
      focal: ui.lerpDouble(focal, focal * scale, amount)!,
      cx: origin.dx,
      cy: origin.dy,
    );
  }

  Rect _projectedBounds(Controller3DModel model, {String? side}) {
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final part in model.parts) {
      final v = part.vertices;
      if (side != null && (v.first < 0) != (side == 'left')) continue;
      for (var i = 0; i < v.length; i += 3) {
        final (x, y, depth) = project(v[i], v[i + 1], v[i + 2]);
        if (depth <= near) continue;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// Play grips extend well below the face buttons. Prefer moving the
  /// target up, reducing zoom only if the pod is taller than the free area.
  ControllerCameraFrame _fitPod(Controller3DModel model, String side, Rect area) {
    final bounds = _projectedBounds(model, side: side);
    final top = math.min(0.0, bounds.top - cy);
    final bottom = math.max(0.0, bounds.bottom - cy);
    if (bottom == top || area.isEmpty) return this;
    final scale = math.min(1.0, area.height / (bottom - top));
    final center = math.max(area.top - top * scale, math.min(cy, area.bottom - bottom * scale));
    return ControllerCameraFrame._(
      eye: eye,
      right: right,
      up: up,
      forward: forward,
      focal: focal * scale,
      cx: cx,
      cy: center,
    );
  }

  /// Projects a world point to `(screenX, screenY, cameraDepth)`; depth is -1
  /// behind the near plane.
  (double sx, double sy, double cz) project(double wx, double wy, double wz) {
    final dx = wx - eye.x;
    final dy = wy - eye.y;
    final dz = wz - eye.z;
    final cz = dx * forward.x + dy * forward.y + dz * forward.z;
    if (cz <= near) return (0, 0, -1);
    final camX = dx * right.x + dy * right.y + dz * right.z;
    final camY = dx * up.x + dy * up.y + dz * up.z;
    final invZ = focal / cz;
    return (cx + camX * invZ, cy - camY * invZ, cz);
  }
}

enum _Ink { body, label, texture }

/// Per-part ink and hardware colors shared by every camera pose.
class _ModelInk {
  final List<_Ink> kinds;
  final List<Color?> tints;

  _ModelInk(this.kinds, this.tints);

  static final _cache = Expando<_ModelInk>();

  static _ModelInk of(Controller3DModel model) => _cache[model] ??= _build(model);

  static _ModelInk _build(Controller3DModel model) {
    final kinds = <_Ink>[];
    final tints = <Color?>[];
    for (final part in model.parts) {
      final name = part.name.replaceFirst(RegExp(r'\.\d+$'), '').replaceFirst(RegExp(r'^Rear '), '');
      final kind = RegExp(r'grip|Texture|Rib').hasMatch(name)
          ? _Ink.texture
          : RegExp(r'^(Legend|Power (ring|line)|Light pipe|Indicator)').hasMatch(name)
          ? _Ink.label
          : _Ink.body;
      kinds.add(kind);
      Color? tint;
      if (RegExp(r'^Legend [YZBA]$').hasMatch(name)) {
        tint = const Color(0xFFFFFFFF);
      } else if (kind != _Ink.texture) {
        // Keep the hardware color of a button, as the rider knows it.
        final anchor = part.buttonId == null ? null : model.buttonsById[part.buttonId];
        if (_saturated(part.color)) {
          tint = anchor != null && _saturated(anchor.color) ? anchor.color : part.color;
        }
      }
      tints.add(tint);
    }
    return _ModelInk(kinds, tints);
  }

  static bool _saturated(Color c) {
    final hi = math.max(c.r, math.max(c.g, c.b));
    final lo = math.min(c.r, math.min(c.g, c.b));
    return hi - lo > .30;
  }
}

/// A colored region of the drawing: flat triangles, optionally clipped to
/// where their part is the nearest surface.
class _Fill {
  final ui.Vertices vertices;
  final Path? clip;

  _Fill(this.vertices, this.clip);
}

extension RideHood on Mesh3DPart {
  String? get hoodPaddle => switch (name) {
    'HoodLeft' || 'CarrierLeft' || 'Paddle seatLeft' => 'paddleLeftInward',
    'HoodRight' || 'CarrierRight' || 'Paddle seatRight' => 'paddleRightInward',
    _ => null,
  };
}

/// One rendered frame of the contour drawing: flat fills plus visible ink
/// lines, and the depth buffer that decided what is hidden.
class ControllerInkScene {
  final ControllerCameraFrame frame;
  final ControllerInkPalette palette;
  final bool highlightingUnassigned;
  Color get highlightColor => highlightingUnassigned
      ? (palette == ControllerInkPalette.dark ? const Color(0xFF49E5CD) : const Color(0xFF007D72))
      : palette.accent;
  final List<_Fill> _fills = [];
  final _controlBounds = <String, Rect>{};
  final Path outline = Path();
  final Path seams = Path();
  final Path focusOutline = Path();
  final Path focusSeams = Path();

  final Float32List _depth; // 1/z of the nearest surface, 0 = background
  final Uint16List _ids; // 1 + index of the nearest part
  final int _bw;
  final int _bh;
  final double _scale;

  ControllerInkScene._(
    this.frame,
    this.palette,
    this.highlightingUnassigned,
    this._depth,
    this._ids,
    this._bw,
    this._bh,
    this._scale,
  );

  /// Approximate stroke widths, in logical pixels.
  static const outerWidth = 1.7;
  static const innerWidth = .88;

  /// Silhouettes inside a single part are inked only across a real step in
  /// depth, so small ridges and bevels stay clean.
  static const _minStep = 0.17;

  /// Scene units of depth per unit of a part's authored depth bias.
  static const _biasDepth = 0.1;

  /// Depth slack for legends and textures, which are embedded in their keys.
  static const _decalSlack = 0.05;

  /// Frontmost physical button at a local canvas position. Markings share
  /// the underlying keycap's hit area because only bodies write part IDs.
  String? buttonAt(Controller3DModel model, Offset local) => partAt(model, local)?.buttonId;

  Mesh3DPart? partAt(Controller3DModel model, Offset local) {
    final x = (local.dx * _scale).floor();
    final y = (local.dy * _scale).floor();
    if (x < 0 || y < 0 || x >= _bw || y >= _bh) return null;
    final id = _ids[y * _bw + x];
    return id == 0 ? null : model.parts[id - 1];
  }

  // The Ride Power Up cap faces away in the paddle view, but a strip of
  // its orange side is still exposed. Center the target on that strip.
  Offset? powerUpCenter(Controller3DModel model, String id) {
    final bounds = _controlBounds[id];
    if (bounds == null) return null;
    final center = bounds.center;
    if (buttonAt(model, center) == id) return center;
    // A diagonal sliver can leave the bounds' midpoint on the housing.
    Offset? nearest;
    var best = double.infinity;
    for (var y = bounds.top; y < bounds.bottom; y += 1 / _scale) {
      for (var x = bounds.left; x < bounds.right; x += 1 / _scale) {
        final point = Offset(x, y);
        final distance = (point - center).distanceSquared;
        if (distance < best && buttonAt(model, point) == id) {
          nearest = point;
          best = distance;
        }
      }
    }
    return nearest;
  }

  /// In the front view of Play, only the orange lip of the rocker shows.
  /// Anchor each direction to a visible pixel on its half of that lip.
  Offset? paddleEdge(Controller3DModel model, Button3DAnchor anchor) {
    final id = anchor.id.replaceFirst('Outward', 'Inward');
    final bounds = _controlBounds[id];
    if (bounds == null || bounds.width < 4) return null;
    final right = (anchor.side == 'left') == anchor.id.endsWith('Inward');
    final x = bounds.left + bounds.width * (right ? .75 : .25);
    for (var y = bounds.top; y < bounds.bottom; y += 1 / _scale) {
      final point = Offset(x, y);
      if (buttonAt(model, point) == id) return point;
    }
    return null;
  }

  /// Whether a world point at [sx],[sy] with camera depth [cz] is not hidden
  /// behind a nearer surface.
  bool isVisible(double sx, double sy, double cz, {double slack = 0}) =>
      _visible(sx, sy, cz, _tolerance(cz) + slack, 1);

  static double _tolerance(double cz) => 0.004 + 0.002 * cz;

  bool _visible(double sx, double sy, double cz, double tol, int radius) {
    final px = (sx * _scale).floor();
    final py = (sy * _scale).floor();
    // A surface is in front only when it is nearer than the point by [tol].
    final limit = 1 / math.max(cz - tol, ControllerCameraFrame.near);
    for (var y = py - radius; y <= py + radius; y++) {
      if (y < 0 || y >= _bh) return true;
      final row = y * _bw;
      for (var x = px - radius; x <= px + radius; x++) {
        if (x < 0 || x >= _bw) return true;
        if (_depth[row + x] <= limit) return true;
      }
    }
    return false;
  }

  void dispose() {
    for (final fill in _fills) {
      fill.vertices.dispose();
    }
  }

  /// The hardware color a button is drawn in, if it isn't plain paper.
  Color? tintOf(Controller3DModel model, String buttonId) {
    final ink = _ModelInk.of(model);
    final id = buttonId.replaceFirst('Outward', 'Inward');
    for (var p = 0; p < model.parts.length; p++) {
      if (model.parts[p].buttonId == id && ink.kinds[p] == _Ink.body) return ink.tints[p];
    }
    return null;
  }

  static ControllerInkScene build({
    required Controller3DModel model,
    required CameraPose pose,
    required Size size,
    Rect? framing,
    required String? selectedButtonId,
    String? previewButtonId,
    String? previewHoodPaddle,
    double overviewFit = 0,
    Rect? previewView,
    bool moving = false,
    // Only a disposed frame from the same viewport may donate its buffers.
    ControllerInkScene? recycle,
    Set<String>? unassignedIds,
    required bool isDark,
  }) {
    // Fit the camera to the unobstructed area, but rasterize the entire
    // viewport so contours continue behind floating controls.
    var frame = ControllerCameraFrame.fromPose(pose, framing?.size ?? size, origin: framing?.topLeft ?? Offset.zero);
    if (overviewFit > 0) frame = frame._fitOverview(model, (Offset.zero & size).deflate(14), overviewFit);
    if (previewView != null) {
      frame = ControllerCameraFrame._(
        eye: frame.eye,
        right: frame.right,
        up: frame.up,
        forward: frame.forward,
        focal: frame.focal * previewView.width,
        cx: frame.cx * previewView.width + size.width * previewView.left,
        cy: frame.cy * previewView.height + size.height * previewView.top,
      );
    }
    final anchor = model.buttonsById[selectedButtonId];
    if (model.modelName == 'zwift_play' && framing != null && anchor != null) {
      // On phones the card spans almost the entire width. Larger screens
      // have space beside the card for the ends of the grips.
      final bottom = size.width <= 420 ? framing.bottom : size.height - 12;
      frame = frame._fitPod(model, anchor.side, Rect.fromLTRB(0, framing.top, size.width, bottom));
    }
    final palette = ControllerInkPalette.of(isDark);
    final ink = _ModelInk.of(model);
    final parts = model.parts;
    // A single physical paddle reports two directions.
    final highlightedId = previewButtonId ?? selectedButtonId;
    final highlighted = {
      for (final id in unassignedIds ?? {if (highlightedId != null) highlightedId})
        id.replaceFirst('Outward', 'Inward'),
    };

    // Depth and part buffers, a little finer than logical pixels.
    // Spend fewer samples during camera motion, then restore full detail
    // for the resting frame and precise hit testing.
    final budget = moving ? 220000 : 480000;
    final scale = math.min(moving ? 1.0 : 1.5, math.sqrt(budget / math.max(1.0, size.width * size.height)));
    final bw = math.max(1, (size.width * scale).ceil());
    final bh = math.max(1, (size.height * scale).ceil());
    final length = bw * bh;
    final reuse = recycle != null && recycle._depth.length == length;
    final depth = reuse ? (recycle._depth..fillRange(0, length, 0)) : Float32List(length);
    final ids = reuse ? (recycle._ids..fillRange(0, length, 0)) : Uint16List(length);
    final scene = ControllerInkScene._(
      frame,
      palette,
      unassignedIds != null,
      depth,
      ids,
      bw,
      bh,
      scale,
    );

    // Project, find the faces turned to the eye, and rasterize them.
    final px = <Float32List>[], py = <Float32List>[], pz = <Float32List>[];
    final front = <Uint8List>[];
    for (var p = 0; p < parts.length; p++) {
      final v = parts[p].vertices;
      final nVerts = v.length ~/ 3;
      final x = Float32List(nVerts), y = Float32List(nVerts), z = Float32List(nVerts);
      // The exporter's layering (keys over bezels over the shell, legends on
      // top) settles near-coplanar contacts, like a polygon offset.
      final offset = parts[p].depthBias * _biasDepth;
      for (var i = 0; i < nVerts; i++) {
        final (sx, sy, cz) = frame.project(v[i * 3], v[i * 3 + 1], v[i * 3 + 2]);
        x[i] = sx;
        y[i] = sy;
        z[i] = cz > 0 ? math.max(cz - offset, .05) : cz;
      }
      final idx = parts[p].indices;
      final f = Uint8List(idx.length ~/ 3);
      for (var t = 0; t < f.length; t++) {
        final i0 = idx[t * 3], i1 = idx[t * 3 + 1], i2 = idx[t * 3 + 2];
        final z0 = z[i0], z1 = z[i1], z2 = z[i2];
        if (z0 <= 0 || z1 <= 0 || z2 <= 0) continue;
        final x0 = x[i0], y0 = y[i0], x1 = x[i1], y1 = y[i1], x2 = x[i2], y2 = y[i2];
        // Y points down on screen, so front faces wind negatively.
        if ((x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0) >= 0) continue;
        f[t] = 1;
        if (ink.kinds[p] != _Ink.body) continue;
        _raster(
          scene._depth,
          scene._ids,
          p + 1,
          bw,
          bh,
          x0 * scale,
          y0 * scale,
          1 / z0,
          x1 * scale,
          y1 * scale,
          1 / z1,
          x2 * scale,
          y2 * scale,
          1 / z2,
        );
      }
      px.add(x);
      py.add(y);
      pz.add(z);
      front.add(f);
    }

    final active = [
      false, // background
      for (final part in parts)
        highlighted.contains(part.buttonId) || (previewHoodPaddle != null && part.hoodPaddle == previewHoodPaddle),
    ];
    scene._buildFills(model, ink, active, px, py, pz, front);
    scene._drawContours(active);
    return scene;
  }

  /// Flat fills: paper needs no paint, so only hardware colors, printed
  /// legends, textures and the focus tint are drawn. Solid parts are clipped
  /// to where they are nearest, so no sorting is needed and nothing leaks
  /// through the parts in front of them.
  void _buildFills(
    Controller3DModel model,
    _ModelInk ink,
    List<bool> active,
    List<Float32List> px,
    List<Float32List> py,
    List<Float32List> pz,
    List<Uint8List> front,
  ) {
    final parts = model.parts;
    final paper = palette.paper, pen = palette.pen, accent = highlightColor;
    final colors = List<Color?>.filled(parts.length, null);
    for (var p = 0; p < parts.length; p++) {
      final selected = active[p + 1];
      final tint = ink.tints[p];
      var sheet = paper;
      var ink0 = pen;
      if (tint != null) {
        if (ink.kinds[p] == _Ink.label) {
          ink0 = tint;
        } else {
          sheet = tint;
        }
      } else if (selected) {
        ink0 = accent;
        sheet = Color.lerp(paper, accent, .17)!;
      }
      final color = switch (ink.kinds[p]) {
        _Ink.body => sheet,
        _Ink.label => ink0,
        _Ink.texture => Color.lerp(sheet, ink0, .42)!,
      };
      // White letters still need painting on colored caps in the light theme.
      if (color != paper || ink.kinds[p] == _Ink.label) colors[p] = color;
    }

    // Visible spans of each solid colored part, grown by a fraction of a
    // pixel so the fill meets its outline.
    final clips = <int, Path>{};
    for (var y = 0; y < _bh; y++) {
      final row = y * _bw;
      var x = 0;
      while (x < _bw) {
        final id = _ids[row + x];
        var end = x + 1;
        while (end < _bw && _ids[row + end] == id) {
          end++;
        }
        if (id != 0 && _depth[row + x] > 0 && colors[id - 1] != null && ink.kinds[id - 1] == _Ink.body) {
          const grow = .7;
          (clips[id - 1] ??= Path()).addRect(
            Rect.fromLTRB((x - grow) / _scale, (y - grow) / _scale, (end + grow) / _scale, (y + 1 + grow) / _scale),
          );
        }
        x = end;
      }
    }

    void add(int p, {required bool clipped}) {
      final color = colors[p];
      if (color == null) return;
      final clip = clipped ? clips[p] : null;
      if (clipped && clip == null) return;
      final id = parts[p].buttonId;
      if (clip != null &&
          id != null &&
          ((model.modelName == 'zwift_play' && model.buttonsById[id]?.group == 'paddle') ||
              (model.modelName == 'zwift_ride' && id.startsWith('powerUp')))) {
        _controlBounds[id] = clip.getBounds();
      }
      final idx = parts[p].indices;
      final x = px[p], y = py[p], z = pz[p], f = front[p];
      final positions = <double>[];
      for (var t = 0; t < f.length; t++) {
        if (f[t] == 0) continue;
        final i0 = idx[t * 3], i1 = idx[t * 3 + 1], i2 = idx[t * 3 + 2];
        if (!clipped) {
          // Printed details are partly sunk into the key they are printed on
          // and always sit on top of it; only skip faces clearly behind
          // something else.
          final cx = (x[i0] + x[i1] + x[i2]) / 3, cy = (y[i0] + y[i1] + y[i2]) / 3;
          final cz = (z[i0] + z[i1] + z[i2]) / 3;
          final tol = _tolerance(cz) * 2 + _decalSlack;
          if (!_visible(cx, cy, cz, tol, 0) &&
              !_visible(x[i0] * .7 + cx * .3, y[i0] * .7 + cy * .3, z[i0] * .7 + cz * .3, tol, 0) &&
              !_visible(x[i1] * .7 + cx * .3, y[i1] * .7 + cy * .3, z[i1] * .7 + cz * .3, tol, 0) &&
              !_visible(x[i2] * .7 + cx * .3, y[i2] * .7 + cy * .3, z[i2] * .7 + cz * .3, tol, 0)) {
            continue;
          }
        }
        positions.addAll([x[i0], y[i0], x[i1], y[i1], x[i2], y[i2]]);
      }
      if (positions.isEmpty) return;
      final argb = color.toARGB32();
      _fills.add(
        _Fill(
          ui.Vertices.raw(
            ui.VertexMode.triangles,
            Float32List.fromList(positions),
            colors: Int32List(positions.length ~/ 2)..fillRange(0, positions.length ~/ 2, argb),
          ),
          clip,
        ),
      );
    }

    for (var p = 0; p < parts.length; p++) {
      if (ink.kinds[p] == _Ink.body) add(p, clipped: true);
    }
    for (final kind in [_Ink.texture, _Ink.label]) {
      for (var p = 0; p < parts.length; p++) {
        if (ink.kinds[p] == kind) add(p, clipped: false);
      }
    }
  }

  /// Follow boundaries in the visible part map, as in the WebGL preview.
  /// Only a change of part or a real jump in depth should produce ink.
  /// This includes the edge of a recessed key without intersecting meshes.
  void _drawContours(List<bool> active) {
    final stride = _bw + 1;
    final graphs = List.generate(4, (_) => <int, int>{});
    void edge(int a, int b, int start, int delta) {
      final left = _ids[a], right = _ids[b];
      if (left == right) {
        if (left == 0) return;
        // Inverse depths avoid a division per pixel.
        final za = _depth[a], zb = _depth[b];
        if ((za - zb).abs() <= _minStep * za * zb) return;
      }
      final style = (left == 0 || right == 0 ? 1 : 0) + (active[left] || active[right] ? 2 : 0);
      final graph = graphs[style];
      final end = start + delta;
      final bit = delta == 1 ? 1 : 2;
      graph[start] = (graph[start] ?? 0) | bit;
      graph[end] = (graph[end] ?? 0) | (bit << 2);
    }

    for (var y = 0; y < _bh; y++) {
      var v = y * stride;
      for (var i = y * _bw; i < (y + 1) * _bw; i++, v++) {
        if (_ids[i] == 0 && (i == 0 || _ids[i - 1] == 0) && (y == 0 || _ids[i - _bw] == 0)) continue;
        if (v > y * stride) edge(i - 1, i, v, stride);
        if (y > 0) edge(i - _bw, i, v, 1);
      }
    }

    // Stitch adjacent edges before smoothing away the sample grid. Preserve
    // endpoints where a thin seam meets the heavier exterior outline.
    final paths = [seams, outline, focusSeams, focusOutline];
    final offsets = [1, stride, -1, -stride];
    for (var style = 0; style < graphs.length; style++) {
      final graph = graphs[style], path = paths[style];
      final chain = <int>[];
      void walk(int start) {
        chain.clear();
        var v = start;
        chain.add(v);
        while (graph[v] != 0) {
          final mask = graph[v]!;
          final bit = mask & -mask;
          graph[v] = mask ^ bit;
          final dir = bit.bitLength - 1;
          v += offsets[dir];
          graph[v] = graph[v]! ^ (1 << (dir ^ 2));
          chain.add(v);
          if (v == start) break;
        }
        final n = chain.length - 1;
        if (n < 3) return;
        final loop = start == v;
        if (loop && n < 7) return;
        for (var i = 0; i <= n; i += 2) {
          final j = i == n - 1 ? n : i;
          final radius = loop ? 3 : math.min(3, math.min(j, n - j));
          var x = 0, y = 0;
          for (var k = j - radius; k <= j + radius; k++) {
            final p = chain[loop ? k % n : k];
            x += p % stride;
            y += p ~/ stride;
          }
          final scale = 1 / ((2 * radius + 1) * _scale);
          if (i == 0) {
            path.moveTo(x * scale, y * scale);
          } else {
            path.lineTo(x * scale, y * scale);
          }
        }
        if (loop) path.close();
      }

      for (final v in graph.keys) {
        final mask = graph[v]!;
        if (mask != 0 && (mask & (mask - 1)) == 0) walk(v);
      }
      for (final v in graph.keys) {
        if (graph[v] != 0) walk(v);
      }
    }
  }

  static void _raster(
    Float32List buf,
    Uint16List ids,
    int id,
    int bw,
    int bh,
    double x0,
    double y0,
    double w0,
    double x1,
    double y1,
    double w1,
    double x2,
    double y2,
    double w2,
  ) {
    var area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (area.abs() < 1e-9) return;
    if (area < 0) {
      final tx = x1, ty = y1, tw = w1;
      x1 = x2;
      y1 = y2;
      w1 = w2;
      x2 = tx;
      y2 = ty;
      w2 = tw;
      area = -area;
    }
    final minX = math.max(0, (math.min(x0, math.min(x1, x2)) - .5).ceil());
    final maxX = math.min(bw - 1, (math.max(x0, math.max(x1, x2)) - .5).floor());
    final minY = math.max(0, (math.min(y0, math.min(y1, y2)) - .5).ceil());
    final maxY = math.min(bh - 1, (math.max(y0, math.max(y1, y2)) - .5).floor());
    if (minX > maxX || minY > maxY) return;
    final inv = 1 / area;
    // Edge functions, stepped per pixel.
    final a0 = -(y2 - y1), a1 = -(y0 - y2), a2 = -(y1 - y0);
    for (var y = minY; y <= maxY; y++) {
      final cy = y + .5;
      final sx = minX + .5;
      var e0 = (x2 - x1) * (cy - y1) - (y2 - y1) * (sx - x1);
      var e1 = (x0 - x2) * (cy - y2) - (y0 - y2) * (sx - x2);
      var e2 = (x1 - x0) * (cy - y0) - (y1 - y0) * (sx - x0);
      final row = y * bw;
      for (var x = minX; x <= maxX; x++) {
        if (e0 >= 0 && e1 >= 0 && e2 >= 0) {
          final w = (e0 * w0 + e1 * w1 + e2 * w2) * inv;
          if (w > buf[row + x]) {
            buf[row + x] = w;
            ids[row + x] = id;
          }
        }
        e0 += a0;
        e1 += a1;
        e2 += a2;
      }
    }
  }
}

/// Paints a [ControllerInkScene]: flat fills under clean, round-capped ink.
class ControllerInkPainter extends CustomPainter {
  final ControllerInkScene scene;

  ControllerInkPainter(this.scene);

  @override
  void paint(Canvas canvas, Size size) {
    final s = scene;
    final flat = Paint();
    for (final fill in s._fills) {
      if (fill.clip != null) {
        canvas
          ..save()
          ..clipPath(fill.clip!, doAntiAlias: false);
      }
      canvas.drawVertices(fill.vertices, BlendMode.srcOver, flat);
      if (fill.clip != null) canvas.restore();
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(
      s.seams,
      stroke
        ..color = s.palette.pen
        ..strokeWidth = ControllerInkScene.innerWidth,
    );
    canvas.drawPath(s.outline, stroke..strokeWidth = ControllerInkScene.outerWidth);
    if (s.highlightingUnassigned) {
      // Separate the filter outline from colored keycaps and dark bezels.
      stroke
        ..color = s.palette.paper
        ..strokeWidth = 5;
      canvas.drawPath(s.focusSeams, stroke);
      canvas.drawPath(s.focusOutline, stroke);
    }
    canvas.drawPath(
      s.focusSeams,
      stroke
        ..color = s.highlightColor
        ..strokeWidth = s.highlightingUnassigned ? 2.5 : ControllerInkScene.innerWidth + .45,
    );
    canvas.drawPath(
      s.focusOutline,
      stroke..strokeWidth = s.highlightingUnassigned ? 2.5 : ControllerInkScene.outerWidth + .2,
    );
  }

  @override
  bool shouldRepaint(covariant ControllerInkPainter old) => old.scene != scene;
}
