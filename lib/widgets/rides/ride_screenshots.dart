import 'dart:async';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/rides/ride_files.dart';
import 'package:bike_control/services/workout/ride_screenshot.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:intl/intl.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The screenshots BikeControl captured during a ride: a thumbnail and the
/// time of each, opening the image on tap. One the rider moved or deleted
/// since stays listed, marked as gone.
class RideScreenshots extends StatelessWidget {
  const RideScreenshots({super.key, required this.screenshots});

  final List<RideScreenshot> screenshots;

  static const double _thumbWidth = 64;
  static const double _thumbHeight = 40;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final time = DateFormat.Hms(Intl.getCurrentLocale());
    return BkGroupedSection(
      key: const ValueKey('ride-screenshots'),
      header: l10n.ridesScreenshots,
      dividerIndent: BkGroupedSection.inset + _thumbWidth + BkGroupedRow.gap,
      children: [
        for (final (i, shot) in screenshots.indexed)
          _row(context, l10n, cs, time, i, shot, exists: shot.file.existsSync()),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme cs,
    DateFormat time,
    int index,
    RideScreenshot shot, {
    required bool exists,
  }) {
    final placeholder = Icon(LucideIcons.imageOff, size: 18, color: cs.mutedForeground);
    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: _thumbWidth,
        height: _thumbHeight,
        color: cs.muted,
        alignment: Alignment.center,
        child: exists
            ? Image.file(
                shot.file,
                width: _thumbWidth,
                height: _thumbHeight,
                fit: BoxFit.cover,
                cacheWidth: (_thumbWidth * 2).round(),
                errorBuilder: (_, _, _) => placeholder,
              )
            : placeholder,
      ),
    );
    return BkGroupedRow(
      key: ValueKey('ride-screenshot-$index'),
      leading: thumb,
      title: time.format(shot.takenAt.toLocal()),
      subtitle: exists ? shot.fileName : l10n.ridesScreenshotMissing,
      chevron: exists,
      onPressed: exists ? () => unawaited(_open(shot)) : null,
    );
  }

  Future<void> _open(RideScreenshot shot) async {
    try {
      await RideFileActions.instance.openFile(shot.file);
    } catch (e, s) {
      await recordError(e, s, context: 'RideScreenshots.open');
    }
  }
}
