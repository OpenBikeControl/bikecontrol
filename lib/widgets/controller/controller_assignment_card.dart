import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/keymap/hold_action_warning.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/button_widget.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Shared by the model view and the controller button popup.
class ControllerAssignmentCard extends StatelessWidget {
  final ControllerButton button;
  final Keymap keymap;
  final VoidCallback? onFocus;
  final void Function(ControllerButton, ButtonTrigger) onEdit;

  const ControllerAssignmentCard({
    super.key,
    required this.button,
    required this.keymap,
    this.onFocus,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final header = Row(
      spacing: 8,
      children: [
        ButtonWidget(button: button, size: 26),
        Expanded(
          child: Text(
            button.displayName.length == 1 ? context.i18n.deviceButton(button.displayName) : button.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.typography.small.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (onFocus != null) Icon(LucideIcons.focus, size: 15, color: cs.mutedForeground),
      ],
    );
    // The pinned card fits a fixed camera layout. The popup can grow with
    // text and keeps a full touch target for each gesture.
    Widget slot(Widget child) => onFocus == null
        ? ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: child)
        : Expanded(child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.border),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .08), blurRadius: 16, offset: const Offset(0, 5))],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            slot(onFocus == null ? header : BkTappable(onPressed: onFocus, child: header)),
            for (final trigger in ButtonTrigger.values) slot(_row(context, trigger)),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ButtonTrigger trigger) {
    final cs = Theme.of(context).colorScheme;
    final pair = keymap.getKeyPair(button, trigger: trigger);
    final assigned = pair != null && !pair.hasNoAction;
    final label = assigned ? pair.actionLabel : context.i18n.noActionAssignedShort;
    final waiting =
        assigned && (label == context.i18n.actionWaitsForConnectionMethod || label == context.i18n.noActionAssigned);
    final action = displayedControllerAction(pair?.inGameAction);
    final title = waiting ? action?.title ?? pair.logicalKey?.keyLabel ?? label : label;
    final icon = pair?.icon ?? action?.icon;
    return BkTappable(
      key: ValueKey('model-assignment-${button.name}-${trigger.name}'),
      onPressed: () => onEdit(button, trigger),
      borderRadius: BorderRadius.circular(8),
      wash: true,
      child: Row(
        spacing: 6,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              trigger.title,
              maxLines: onFocus == null ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
            ),
          ),
          Expanded(
            flex: 7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(color: cs.muted.withValues(alpha: .65), borderRadius: BorderRadius.circular(8)),
              child: Row(
                spacing: 5,
                children: [
                  if (assigned && icon != null) Icon(icon, size: 14, color: cs.foreground),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: onFocus == null ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.xSmall.copyWith(
                        fontWeight: assigned ? FontWeight.w600 : FontWeight.w400,
                        color: assigned ? cs.foreground : cs.mutedForeground,
                      ),
                    ),
                  ),
                  if (pair?.holdActionOnClick == true)
                    const HoldActionMarker(announce: true)
                  else if (waiting)
                    Tooltip(
                      tooltip: (_) => TooltipContainer(child: Text(label)),
                      child: Icon(LucideIcons.triangleAlert, size: 14, color: cs.mutedForeground),
                    )
                  else
                    Icon(assigned ? LucideIcons.chevronRight : LucideIcons.plus, size: 13, color: cs.mutedForeground),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The connector follows the projected key, stopping outside the letter.
class AssignmentLeader extends CustomPainter {
  final Rect card;
  final Offset to;
  final bool vertical;
  final Color color;
  final Color paper;
  const AssignmentLeader(this.card, this.to, this.vertical, this.color, this.paper);

  @override
  void paint(Canvas canvas, Size size) {
    // Approach far buttons around the outside of the drawing. Keep a
    // small gap at the cap for the animated selection ring.
    final points = <Offset>[];
    // A hover preview can sit above or to the right of its target.
    if (vertical && to.dy > card.bottom) {
      final x = to.dx.clamp(card.left + 24, card.right - 24);
      points.addAll([Offset(x, card.bottom), to - const Offset(0, 24)]);
    } else if (!vertical && to.dx < card.left) {
      final y = to.dy.clamp(card.top + 24, card.bottom - 24);
      points.addAll([Offset(card.left, y), to + const Offset(24, 0)]);
    } else if (vertical) {
      final mid = card.top - 16;
      if (to.dy < card.top * .48) {
        final left = to.dx < card.center.dx;
        final side = left ? 12.0 : size.width - 12;
        final start = left ? card.left + 32 : card.right - 32;
        points.addAll([
          Offset(start, card.top),
          Offset(start, mid),
          Offset(side, mid),
          Offset(side, to.dy),
          to + Offset(left ? -24 : 24, 0),
        ]);
      } else {
        final x = to.dx.clamp(card.left + 24, card.right - 24);
        points.addAll([Offset(x, card.top), Offset(x, mid), Offset(to.dx, mid), to + const Offset(0, 24)]);
      }
    } else if (to.dx > card.right + (size.width - card.right) * .60) {
      final above = to.dy < card.center.dy + 12;
      final lane = above ? 54.0 : size.height - 26;
      final start = above ? card.topCenter : card.bottomCenter;
      points.addAll([start, Offset(start.dx, lane), Offset(to.dx, lane), to + Offset(0, above ? -24 : 24)]);
    } else {
      final y = to.dy.clamp(card.top + 24, card.bottom - 24);
      final mid = card.right + 18;
      points.addAll([Offset(card.right, y), Offset(mid, y), Offset(mid, to.dy), to - const Offset(24, 0)]);
    }
    final tip = points.last;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final corner = points[i];
      Offset toward(Offset next) {
        final delta = next - corner;
        return corner + delta * (delta.distance > 16 ? 8 / delta.distance : .5);
      }

      final enter = toward(points[i - 1]), exit = toward(points[i + 1]);
      path
        ..lineTo(enter.dx, enter.dy)
        ..quadraticBezierTo(corner.dx, corner.dy, exit.dx, exit.dy);
    }
    path.lineTo(tip.dx, tip.dy);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = 3.5
        ..color = paper.withValues(alpha: .85),
    );
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = 1.35
        ..color = color.withValues(alpha: .8),
    );
    canvas.drawCircle(tip, 3, paint..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(AssignmentLeader old) =>
      old.card != card || old.to != to || old.vertical != vertical || old.color != color || old.paper != paper;
}
