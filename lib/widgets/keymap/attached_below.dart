import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// [top] with [bottom] hanging right under it, both left-aligned, as one
/// piece: a picked card and the setting that belongs to it.
///
/// [bottom]'s fill ([color]) is painted here, not by [bottom] itself, because
/// its corners depend on both widths, known only once both are laid out. Its
/// top left is always square, flush with [top]'s left edge. Its top right is
/// square too while [top] reaches past it (a rounded corner there would cut
/// a notch under [top]) and rounded once [bottom] is the wider one.
class AttachedBelow extends MultiChildRenderObjectWidget {
  AttachedBelow({
    super.key,
    required Widget top,
    required Widget bottom,
    required this.color,
    this.radius = 12,
  }) : super(children: [top, bottom]);

  final Color color;
  final double radius;

  /// [bottom]'s corners for these widths.
  @visibleForTesting
  static BorderRadius bottomRadius({required double topWidth, required double bottomWidth, required double radius}) {
    final r = Radius.circular(radius);
    // Half a pixel either way is the same width.
    final topReachesPast = topWidth >= bottomWidth - 0.5;
    return BorderRadius.only(topRight: topReachesPast ? Radius.zero : r, bottomLeft: r, bottomRight: r);
  }

  @override
  RenderAttachedBelow createRenderObject(BuildContext context) => RenderAttachedBelow(color: color, radius: radius);

  @override
  void updateRenderObject(BuildContext context, RenderAttachedBelow renderObject) {
    renderObject
      ..color = color
      ..radius = radius;
  }
}

class _AttachedBelowParentData extends ContainerBoxParentData<RenderBox> {}

class RenderAttachedBelow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _AttachedBelowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _AttachedBelowParentData> {
  RenderAttachedBelow({required Color color, required double radius}) : _color = color, _radius = radius;

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  RenderBox get _top => firstChild!;
  RenderBox get _bottom => childAfter(firstChild!)!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _AttachedBelowParentData) child.parentData = _AttachedBelowParentData();
  }

  @override
  void performLayout() {
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    _top.layout(loose, parentUsesSize: true);
    _bottom.layout(loose, parentUsesSize: true);
    (_top.parentData! as _AttachedBelowParentData).offset = Offset.zero;
    (_bottom.parentData! as _AttachedBelowParentData).offset = Offset(0, _top.size.height);
    size = constraints.constrain(
      Size(
        _top.size.width > _bottom.size.width ? _top.size.width : _bottom.size.width,
        _top.size.height + _bottom.size.height,
      ),
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final a = _top.getMinIntrinsicWidth(double.infinity);
    final b = _bottom.getMinIntrinsicWidth(double.infinity);
    return a > b ? a : b;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final a = _top.getMaxIntrinsicWidth(double.infinity);
    final b = _bottom.getMaxIntrinsicWidth(double.infinity);
    return a > b ? a : b;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _top.getMinIntrinsicHeight(width) + _bottom.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _top.getMaxIntrinsicHeight(width) + _bottom.getMaxIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    final t = _top.getDryLayout(loose);
    final b = _bottom.getDryLayout(loose);
    return constraints.constrain(Size(t.width > b.width ? t.width : b.width, t.height + b.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final bottomOffset = offset + (_bottom.parentData! as _AttachedBelowParentData).offset;
    final corners = AttachedBelow.bottomRadius(
      topWidth: _top.size.width,
      bottomWidth: _bottom.size.width,
      radius: _radius,
    );
    context.canvas.drawRRect(corners.toRRect(bottomOffset & _bottom.size), Paint()..color = _color);
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
