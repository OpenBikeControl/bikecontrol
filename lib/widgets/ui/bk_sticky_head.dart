import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// [head] over [body]; while the page around them scrolls, the head stays at
/// its top edge until the body has scrolled past. Give the head its own
/// background: the body moves under it.
///
/// For a column inside a scrolling page, where slivers can't reach. A head
/// taller than half the page scrolls along instead, or nothing would be left
/// to see of the body.
class BkStickyHead extends StatelessWidget {
  const BkStickyHead({super.key, required this.head, required this.body});

  final Widget head;
  final Widget body;

  @override
  Widget build(BuildContext context) => _StickyHead(scrollable: Scrollable.maybeOf(context), children: [body, head]);
}

class _StickyHead extends MultiChildRenderObjectWidget {
  const _StickyHead({required this.scrollable, required super.children});

  final ScrollableState? scrollable;

  @override
  RenderBkStickyHead createRenderObject(BuildContext context) =>
      RenderBkStickyHead(scrollable: scrollable, position: scrollable?.position);

  @override
  void updateRenderObject(BuildContext context, RenderBkStickyHead renderObject) => renderObject
    ..scrollable = scrollable
    ..position = scrollable?.position;
}

class _StickyParentData extends ContainerBoxParentData<RenderBox> {}

class RenderBkStickyHead extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StickyParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StickyParentData> {
  RenderBkStickyHead({this.scrollable, ScrollPosition? position}) : _position = position;

  ScrollableState? scrollable;

  ScrollPosition? _position;
  set position(ScrollPosition? value) {
    if (identical(value, _position)) return;
    if (attached) _position?.removeListener(_scrolled);
    _position = value;
    if (attached) _position?.addListener(_scrolled);
    _scrolled();
  }

  // Painted after the body, so it's the last child.
  RenderBox get _body => firstChild!;
  RenderBox get _head => lastChild!;

  void _scrolled() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(_scrolled);
  }

  @override
  void detach() {
    _position?.removeListener(_scrolled);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StickyParentData) child.parentData = _StickyParentData();
  }

  @override
  void performLayout() {
    final width = BoxConstraints.tightFor(width: constraints.maxWidth);
    _head.layout(width, parentUsesSize: true);
    _body.layout(width, parentUsesSize: true);
    (_body.parentData! as _StickyParentData).offset = Offset(0, _head.size.height);
    size = constraints.constrain(Size(constraints.maxWidth, _head.size.height + _body.size.height));
  }

  /// How far down the head sits right now, so that it stays in view.
  double get _headTop {
    final page = scrollable?.mounted == true ? scrollable!.context.findRenderObject() : null;
    if (page is! RenderBox || !page.hasSize || _head.size.height > page.size.height / 2) return 0;
    final top = localToGlobal(Offset.zero, ancestor: page).dy;
    return (-top).clamp(0.0, max(0.0, size.height - _head.size.height));
  }

  void _place() => (_head.parentData! as _StickyParentData).offset = Offset(0, _headTop);

  @override
  void paint(PaintingContext context, Offset offset) {
    _place();
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
