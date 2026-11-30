import 'dart:math' as math;

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/widgets/ui/bk_motion.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// "150–220 W", "from 150 W", "up to 220 W".
String zoneRangeLabel(AppLocalizations l, ZoneRange range) => switch ((range.floorW, range.ceilingW)) {
  (final f?, final c?) => l.zoneRangeBetween(f, c),
  (final f?, null) => l.zoneRangeFrom(f),
  (null, final c?) => l.zoneRangeUpTo(c),
  _ => '',
};

/// The rider's power against Zone mode's range, read in one glance: a quiet
/// track, the range filled in on it, the limits' watts under their edges
/// and a dot at the current power.
///
/// The scale is fixed by the range, not by the power, so the zone never
/// slides about as the rider surges; power beyond the scale parks the dot
/// at the end.
class ZoneBand extends StatelessWidget {
  const ZoneBand({super.key, required this.range, required this.powerW, this.dim = false});

  final ZoneRange range;

  /// Null hides the dot (no reading yet, or the settings preview).
  final int? powerW;

  /// Paused or asleep: drawn, but quiet.
  final bool dim;

  static const double _track = 8;
  static const double _dot = 14;

  /// The watts at each end of the scale.
  static (double, double) scaleOf(ZoneRange range) {
    final floor = range.floorW?.toDouble();
    final ceiling = range.ceilingW?.toDouble();
    final lo = floor != null ? floor * 0.6 : ceiling! * 0.4;
    final hi = ceiling != null ? ceiling * 1.3 : floor! * 1.6;
    return (lo, hi);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = AppLocalizations.of(context);
    final (lo, hi) = scaleOf(range);
    double at(num w) => ((w - lo) / (hi - lo)).clamp(0.0, 1.0);
    final from = range.floorW == null ? 0.0 : at(range.floorW!);
    final to = range.ceilingW == null ? 1.0 : at(range.ceilingW!);
    final power = powerW;
    final label = power == null ? zoneRangeLabel(l, range) : l.zoneBandSemantics(zoneRangeLabel(l, range), power);
    final tickStyle = BkNumerals.display(
      (context.typography.small.fontSize ?? 14),
      color: cs.mutedForeground,
      fontWeight: FontWeight.w600,
    );
    final duration = BkMotion.of(context);

    return Semantics(
      label: label,
      excludeSemantics: true,
      child: AnimatedOpacity(
        opacity: dim ? 0.45 : 1,
        duration: duration,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            // The dot's centre stays on the track, never half off its end.
            final usable = width - _dot;
            Widget tick(String text, double fraction, {required bool alignEnd}) => Positioned(
              top: _dot + 4,
              left: alignEnd ? null : (_dot / 2 + usable * fraction).clamp(0.0, width),
              right: alignEnd ? (width - _dot / 2 - usable * fraction).clamp(0.0, width) : null,
              child: Text(text, maxLines: 1, style: tickStyle),
            );
            final tickHeight = (tickStyle.fontSize ?? 14) * 1.2 * MediaQuery.textScalerOf(context).scale(1);
            return SizedBox(
              height: _dot + 4 + tickHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // The whole scale: a quiet track.
                  Positioned(
                    top: (_dot - _track) / 2,
                    left: 0,
                    right: 0,
                    height: _track,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(_track / 2)),
                    ),
                  ),
                  // The range, in brand blue: where the rider is meant to be.
                  Positioned(
                    top: (_dot - _track) / 2,
                    left: _dot / 2 + usable * from - (from == 0 ? _dot / 2 : 0),
                    width: math.max(0, usable * (to - from) + (from == 0 ? _dot / 2 : 0) + (to == 1 ? _dot / 2 : 0)),
                    height: _track,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(_track / 2),
                      ),
                    ),
                  ),
                  // The limits' watts under their edges: the floor's
                  // number starts at its edge, the ceiling's ends at its.
                  if (range.floorW case final f?) tick(range.ceilingW == null ? '$f W' : '$f', from, alignEnd: false),
                  if (range.ceilingW case final c?) tick('$c W', to, alignEnd: true),
                  if (power != null)
                    AnimatedPositioned(
                      duration: duration,
                      curve: BkMotion.curve,
                      top: 0,
                      left: usable * at(power),
                      width: _dot,
                      height: _dot,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: cs.foreground,
                          shape: BoxShape.circle,
                          border: Border.all(color: cs.card, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Zone mode's line on Ride's card, under the readings: the band while it
/// watches, and while it holds a limit a strip that says which, at what,
/// for how long, with the way back to SIM.
class ZoneModeLine extends StatelessWidget {
  const ZoneModeLine({super.key, required this.status, required this.range, required this.powerW, this.onRelease});

  final ZoneModeStatus status;
  final ZoneRange range;
  final int? powerW;
  final VoidCallback? onRelease;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = AppLocalizations.of(context);
    final note = switch (status.phase) {
      ZonePhase.paused => l.zonePaused,
      ZonePhase.standby => l.zoneStandby,
      ZonePhase.grace => l.zoneGrace(formatZoneCountdown(status.remaining ?? Duration.zero)),
      _ => null,
    };
    final child = status.enforcing
        ? ZoneEnforcingStrip(key: const ValueKey('zone-enforcing'), status: status, onRelease: onRelease)
        : Column(
            key: const ValueKey('zone-band'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ZoneBand(
                range: range,
                powerW: powerW,
                dim: status.phase == ZonePhase.paused || status.phase == ZonePhase.standby,
              ),
              if (note != null) ...[
                const Gap(2),
                Text(
                  note,
                  key: const ValueKey('zone-note'),
                  style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                ),
              ],
            ],
          );
    return AnimatedSwitcher(
      duration: BkMotion.of(context, const Duration(milliseconds: 220)),
      switchInCurve: BkMotion.curve,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }
}

/// While Zone mode holds a limit: an arrow for the way to go, "Below zone",
/// the watts it holds, the countdown to the hand-back in tabular figures and
/// "Back to SIM". On the muted fill like the last-press strip; brand blue,
/// not a warning colour: this is BikeControl doing what the rider asked.
class ZoneEnforcingStrip extends StatelessWidget {
  const ZoneEnforcingStrip({super.key, required this.status, this.onRelease});

  final ZoneModeStatus status;
  final VoidCallback? onRelease;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = AppLocalizations.of(context);
    final below = status.edge == ZoneEdge.floor;
    final accent = bkAccentText(context);
    final title = below ? l.zoneBelow : l.zoneAbove;
    final countdown = formatZoneCountdown(status.remaining ?? Duration.zero);
    final countdownStyle = BkNumerals.display(
      (context.typography.x2Large.fontSize ?? 24),
      color: cs.foreground,
    );
    return Semantics(
      container: true,
      liveRegion: true,
      label: l.zoneEnforcingSemantics(title, status.targetW ?? 0, countdown),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 2),
        decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(12)),
        // Two lines, so neither the words nor the way back are ever cut: the
        // way to go and the countdown on top, "Back to SIM" under the words.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                  child: Icon(
                    below ? LucideIcons.arrowUp : LucideIcons.arrowDown,
                    size: 17,
                    color: cs.primaryForeground,
                  ),
                ),
                const Gap(10),
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.small.copyWith(fontWeight: FontWeight.w600, color: cs.foreground),
                    ),
                  ),
                ),
                const Gap(8),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: ExcludeSemantics(
                    child: Text(countdown, key: const ValueKey('zone-countdown'), style: countdownStyle),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                // "Back to SIM" under the words it answers; what Zone mode
                // holds is the card's big number already, and screen readers
                // hear it in the strip's label.
                const SizedBox(width: 40 - 16),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: BkTouchTarget.minSize),
                  child: Button.ghost(
                    key: const ValueKey('zone-release'),
                    onPressed: onRelease == null
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            onRelease!();
                          },
                    child: Text(
                      l.zoneBackToSim,
                      style: context.typography.small.copyWith(fontWeight: FontWeight.w600, color: accent),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
