import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lays [child] out at its natural size and draws it [scale] times as large,
/// taking up the scaled room. Unlike a [Transform], the box itself is the
/// scaled size, so whatever sizes a window around the overlay sees it; and
/// taps land where they are drawn.
class OverlayScaleBox extends SingleChildRenderObjectWidget {
  const OverlayScaleBox({super.key, required this.scale, super.child});

  final double scale;

  @override
  RenderOverlayScaleBox createRenderObject(BuildContext context) => RenderOverlayScaleBox(scale);

  @override
  void updateRenderObject(BuildContext context, RenderOverlayScaleBox renderObject) {
    renderObject.scale = scale;
  }
}

class RenderOverlayScaleBox extends RenderProxyBox {
  RenderOverlayScaleBox(this._scale);

  double _scale;
  double get scale => _scale;
  set scale(double value) {
    if (value == _scale) return;
    _scale = value;
    markNeedsLayout();
  }

  BoxConstraints _unscaled(BoxConstraints c) => BoxConstraints(
    minWidth: c.minWidth / _scale,
    maxWidth: c.maxWidth / _scale,
    minHeight: c.minHeight / _scale,
    maxHeight: c.maxHeight / _scale,
  );

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_unscaled(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size * _scale);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return constraints.constrain(child.getDryLayout(_unscaled(constraints)) * _scale);
  }

  @override
  double computeMinIntrinsicWidth(double height) => (child?.getMinIntrinsicWidth(height / _scale) ?? 0) * _scale;

  @override
  double computeMaxIntrinsicWidth(double height) => (child?.getMaxIntrinsicWidth(height / _scale) ?? 0) * _scale;

  @override
  double computeMinIntrinsicHeight(double width) => (child?.getMinIntrinsicHeight(width / _scale) ?? 0) * _scale;

  @override
  double computeMaxIntrinsicHeight(double width) => (child?.getMaxIntrinsicHeight(width / _scale) ?? 0) * _scale;

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) => context.paintChild(child, offset),
      oldLayer: layer is TransformLayer ? layer as TransformLayer : null,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transform);
  }
}
