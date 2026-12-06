import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The card that offers the help assistant: the Help Center's 36 px brand
/// tile, a title, one line under it and a chevron. The whole card is the
/// button.
class HelpAssistantEntryCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onPressed;

  const HelpAssistantEntryCard({super.key, required this.title, required this.subtitle, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      padding: EdgeInsets.zero,
      child: Button.ghost(
        style: const ButtonStyle.ghost().withPadding(padding: const EdgeInsets.fromLTRB(14, 14, 14, 14)),
        onPressed: onPressed,
        child: Row(
          spacing: 11,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(LucideIcons.sparkles, size: 19, color: bkAccentText(context)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: context.typography.large.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.17),
                  ),
                  const Gap(2),
                  Text(subtitle, style: context.typography.xSmall.copyWith(color: cs.mutedForeground)),
                ],
              ),
            ),
            Icon(LucideIcons.chevronRight, size: 16, color: cs.mutedForeground),
          ],
        ),
      ),
    );
  }
}
