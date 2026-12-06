import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/action_groups.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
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

/// The head of one destination in the action picker. A heading, not a
/// control: no fill and no box (a filled band read as one more card), just a
/// hairline across the picker, the destination's mark (an icon tile, or the
/// trainer app's own logo), its name large and bold, and one muted line on
/// how the action gets there.
class ActionDestinationBand extends StatelessWidget {
  const ActionDestinationBand({
    super.key,
    required this.destination,
    required this.title,
    required this.subtitle,
    this.icon,
    this.mark,
  }) : assert((icon == null) != (mark == null), 'an icon or a mark');

  final ActionDestination destination;
  final String title;
  final String subtitle;
  final IconData? icon;

  /// A drawn mark in place of [icon]: the trainer app's logo.
  final Widget? mark;

  static const double markSize = 32;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Container(height: 1, color: cs.border),
          Row(
            spacing: 10,
            children: [
              mark ?? BkIconTile(icon: icon, size: markSize),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title).xLarge.bold,
                    Text(subtitle).xSmall.muted,
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
