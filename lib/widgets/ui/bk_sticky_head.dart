import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// [head] over [body]; once the head has scrolled off the page around them,
/// [stuck], a smaller version of it, stays at the page's top edge until the
/// body has scrolled past too. Give it its own background: the body moves
/// under it.
///
/// For a column inside a scrolling page, where slivers can't reach. The head
/// keeps its place, so nothing jumps when the small one takes over.
class BkStickyHead extends StatefulWidget {
  const BkStickyHead({
    super.key,
    required this.head,
    required this.stuck,
    required this.body,
    required this.stuckHeight,
  });

  final Widget head;
  final WidgetBuilder stuck;
  final Widget body;

  /// About how tall [stuck] is: it shows once no more than that is left of
  /// [head], which it then covers.
  final double stuckHeight;

  @override
  State<BkStickyHead> createState() => _BkStickyHeadState();
}

class _BkStickyHeadState extends State<BkStickyHead> {
  ScrollableState? _scrollable;
  ScrollPosition? _position;
  bool _stuck = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollable = Scrollable.maybeOf(context);
    final position = _scrollable?.position;
    if (identical(position, _position)) return;
    _position?.removeListener(_scrolled);
    _position = position?..addListener(_scrolled);
  }

  @override
  void dispose() {
    _position?.removeListener(_scrolled);
    super.dispose();
  }

  void _scrolled() {
    // A page that got shorter corrects its position while it's laid out.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _update());
    } else {
      _update();
    }
  }

  void _update() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBkStickyHead || !box.hasSize) return;
    final stuck = box.shouldStick(widget.stuckHeight);
    if (stuck != _stuck) setState(() => _stuck = stuck);
  }

  @override
  Widget build(BuildContext context) => _StickyHead(
    scrollable: _scrollable,
    position: _position,
    children: [
      widget.head,
      widget.body,
      if (_stuck) Builder(builder: widget.stuck),
    ],
  );
}

class _StickyHead extends MultiChildRenderObjectWidget {
  const _StickyHead({required this.scrollable, required this.position, required super.children});

  final ScrollableState? scrollable;
  final ScrollPosition? position;

  @override
  RenderBkStickyHead createRenderObject(BuildContext context) =>
      RenderBkStickyHead(scrollable: scrollable, position: position);

  @override
  void updateRenderObject(BuildContext context, RenderBkStickyHead renderObject) => renderObject
    ..scrollable = scrollable
    ..position = position;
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

  RenderBox get _head => firstChild!;
  RenderBox get _body => childAfter(_head)!;

  /// Painted last, over the body.
  RenderBox? get _stuck => childAfter(_body);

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
    _stuck?.layout(width, parentUsesSize: true);
    (_body.parentData! as _StickyParentData).offset = Offset(0, _head.size.height);
    size = constraints.constrain(Size(constraints.maxWidth, _head.size.height + _body.size.height));
  }

  /// The scrolling page around this, and where this starts in it.
  (double height, double top)? get _page {
    final page = scrollable?.mounted == true ? scrollable!.context.findRenderObject() : null;
    if (page is! RenderBox || !page.hasSize) return null;
    return (page.size.height, localToGlobal(Offset.zero, ancestor: page).dy);
  }

  /// Whether no more than [height] is left of the head while the body is
  /// still there. Not on a page so low that little of the body would be seen.
  bool shouldStick(double height) {
    final page = _page;
    if (page == null || height > page.$1 / 2) return false;
    return page.$2 + _head.size.height <= height && page.$2 + size.height > 0;
  }

  void _place() {
    final stuck = _stuck;
    if (stuck == null) return;
    // The last of the body pushes it out.
    final double pageTop = _page?.$2 ?? 0;
    final double top = (-pageTop).clamp(0.0, max(0.0, size.height - stuck.size.height));
    (stuck.parentData! as _StickyParentData).offset = Offset(0, top);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _place();
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
