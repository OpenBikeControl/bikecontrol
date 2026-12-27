import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/action_groups.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The head of one [ActionGroup] in the action picker: a tinted icon in the
/// group's hue and its name, so the groups stay apart while scrolling.
class ActionGroupTitle extends StatelessWidget {
  const ActionGroupTitle({super.key, required this.group});

  final ActionGroup group;

  static IconData iconOf(ActionGroup group) => switch (group) {
    ActionGroup.gears => LucideIcons.cog,
    ActionGroup.trainer => LucideIcons.zap,
    ActionGroup.workout => LucideIcons.timer,
    ActionGroup.ride => LucideIcons.bike,
    ActionGroup.navigate => LucideIcons.move,
    ActionGroup.view => LucideIcons.eye,
    ActionGroup.controller => LucideIcons.gamepad2,
    ActionGroup.system => LucideIcons.settings2,
  };

  static Color hueOf(ActionGroup group) => switch (group) {
    ActionGroup.gears => const Color(0xFF7CB342),
    ActionGroup.trainer => const Color(0xFFF59E0B),
    ActionGroup.workout => const Color(0xFFEC4899),
    ActionGroup.ride => const Color(0xFF14B8A6),
    ActionGroup.navigate => const Color(0xFF3B8EF0),
    ActionGroup.view => const Color(0xFFA27BEF),
    ActionGroup.controller => const Color(0xFFD97757),
    ActionGroup.system => const Color(0xFF94A3B8),
  };

  static String nameOf(BuildContext context, ActionGroup group) {
    final l = context.i18n;
    return switch (group) {
      ActionGroup.gears => l.actionGroupGears,
      ActionGroup.trainer => l.actionGroupTrainer,
      ActionGroup.workout => l.actionGroupWorkout,
      ActionGroup.ride => l.actionGroupRide,
      ActionGroup.navigate => l.actionGroupNavigate,
      ActionGroup.view => l.actionGroupView,
      ActionGroup.controller => l.actionGroupController,
      ActionGroup.system => l.actionGroupSystem,
    };
  }

  @override
  Widget build(BuildContext context) =>
      PickerSectionTitle(text: nameOf(context, group), icon: iconOf(group), hue: hueOf(group));
}

/// A section head inside one of the action picker's destinations: a small
/// icon and the name in the brand's group-header colour, quieter than the
/// [ActionDestinationBand] above it so the destination reads first.
class PickerSectionTitle extends StatelessWidget {
  const PickerSectionTitle({super.key, required this.text, required this.icon, this.hue = const Color(0xFF94A3B8)});

  final String text;
  final IconData icon;

  /// The intent group's hue, kept on the icon so groups stay apart.
  final Color hue;

  @override
  Widget build(BuildContext context) {
    final header = BkBrandColors.of(context).groupHeader;
    return Semantics(
      header: true,
      child: Row(
        spacing: 6,
        children: [
          Icon(icon, size: 14, color: hue),
          Text(text, style: TextStyle(color: header)).xSmall.semiBold,
        ],
      ),
    );
  }
}

/// Where a picked action goes: what decides which band of the picker it
/// sits under.
enum ActionDestination { trainer, trainerApp, thisDevice, accessory }

/// Marks the head of one destination in the action picker's flat list of
/// children; the picker gathers everything after it, up to the next one, into
/// an [ActionDestinationPanel].
class ActionDestinationBand extends StatelessWidget {
  const ActionDestinationBand({
    super.key,
    required this.destination,
    required this.title,
    this.eyebrow,
    this.icon,
    this.mark,
    this.holdsCurrentAction = false,
  }) : assert((icon == null) != (mark == null), 'an icon or a mark');

  final ActionDestination destination;

  /// What kind of destination it is ("Smart trainer"), over [title], when the
  /// title is a name ("KICKR CORE") that doesn't say so itself.
  final String? eyebrow;
  final String title;
  final IconData? icon;

  /// A drawn mark in place of [icon]: the trainer app's logo.
  final Widget? mark;

  /// The button's current action is in this destination: its panel opens.
  final bool holdsCurrentAction;

  static const double markSize = 40;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      spacing: 12,
      children: [
        mark ?? BkIconTile(icon: icon, size: markSize),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (eyebrow case final eyebrow?)
                Text(eyebrow.toUpperCase(), style: TextStyle(color: cs.mutedForeground, letterSpacing: 0.6)).xSmall.semiBold,
              Text(title).large.bold,
            ],
          ),
        ),
      ],
    );
  }
}

/// One destination in the action picker: a bordered panel whose head
/// ([band]) opens and closes it. Closed, it says in one line what's inside
/// ([summary]), so every destination stays in view and only one is open
/// in full at first: the one holding the current action.
class ActionDestinationPanel extends StatefulWidget {
  const ActionDestinationPanel({
    super.key,
    required this.band,
    required this.summary,
    required this.initiallyExpanded,
    required this.child,
  });

  final ActionDestinationBand band;
  final String summary;
  final bool initiallyExpanded;
  final Widget child;

  @override
  State<ActionDestinationPanel> createState() => _ActionDestinationPanelState();
}

class _ActionDestinationPanelState extends State<ActionDestinationPanel> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const radius = 14.0;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: _expanded ? bkStrongBorder(context) : cs.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: BkTappable(
              wash: true,
              expanded: _expanded,
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(child: widget.band),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(LucideIcons.chevronDown, size: 18, color: cs.mutedForeground),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) ...[
            Container(height: 1, color: cs.border),
            Padding(
              // Accessory buttons start directly below the divider, without a group heading.
              padding: widget.band.destination == ActionDestination.accessory
                  ? const EdgeInsets.all(12)
                  : const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: widget.child,
            ),
          ] else ...[
            Container(height: 1, color: cs.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Text(widget.summary, maxLines: 2, overflow: TextOverflow.ellipsis).xSmall.muted,
            ),
          ],
        ],
      ),
    );
  }
}
