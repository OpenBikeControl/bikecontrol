import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

class BKColor {
  static const Color main = Color(0xFF0E74B7);
  static const Color mainEnd = Color(0xFF0E9297);
}

/// A recessed surface one step off the page background — the sidebar and
/// onboarding's step rail. Light: a touch darker than the grouped page, toward the
/// fill. Dark: the page is already the bottom of the tonal ladder (cards and
/// fills sit above it), so the recess goes one step darker still.
Color bkSunkenSurface(BuildContext context) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  return theme.brightness == Brightness.dark
      ? Color.lerp(cs.background, const Color(0xFF000000), 0.35)!
      : Color.lerp(cs.background, cs.muted, 0.5)!;
}

/// Hover wash for tappable card surfaces: the card lifted a step toward the
/// foreground in dark mode, and the fill colour on light cards (white → the
/// grouped fill), so hover reads on both.
Color bkCardHover(BuildContext context) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  return theme.brightness == Brightness.dark
      ? Color.lerp(cs.card, cs.foreground, 0.08)!
      : Color.lerp(cs.card, cs.muted, 0.6)!;
}

/// One step firmer than `colorScheme.border` — the design's `border-strong`,
/// for hairlines that have to stay readable against an inset fill.
Color bkStrongBorder(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Color.lerp(cs.border, cs.mutedForeground, 0.45)!;
}

/// Accent colour for TEXT and links: `primary` in dark mode; on light
/// grounds [BkTheme.lightAccentText], because the brand blue is a hair under
/// 4.5:1 on the grouped page. Fills (buttons, switches) keep `primary`.
Color bkAccentText(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark ? theme.colorScheme.primary : BkTheme.lightAccentText;
}

/// Pressed wash for tappable card surfaces: one step firmer than
/// [bkCardHover], so a press reads while the finger (or button) is down.
Color bkCardPressed(BuildContext context) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  return theme.brightness == Brightness.dark
      ? Color.lerp(cs.card, cs.foreground, 0.14)!
      : Color.lerp(cs.card, cs.muted, 1)!;
}

/// The second sensor of a comparison (power, heart rate, cadence): orange,
/// the opposite of the brand blue, so it never reads as the main line nor
/// as the greys the charts use for heart rate and cadence.
Color bkCompareColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFFF59A3C) : const Color(0xFFE0700F);

/// A card's elevation: a soft brand-tinted shadow on light cards (so white
/// cards lift off the grey page without a border), none in dark mode, where
/// cards separate by tone. See [BkBrandColors.cardShadow].
List<BoxShadow> bkCardShadow(BuildContext context) => BkBrandColors.of(context).cardShadow;

/// The help assistant's brand gradient, start → end, plus the light band that
/// sweeps across it when the mark appears. Lifted in dark mode so the mark
/// reads on dark grounds.
({Color start, Color end, Color light}) bkAssistantGradient(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final start = bkAccentText(context);
  const white = Color(0xFFFFFFFF);
  return (
    start: start,
    end: dark ? Color.lerp(BKColor.mainEnd, white, 0.35)! : BKColor.mainEnd,
    light: Color.lerp(start, white, dark ? 0.75 : 0.6)!,
  );
}

/// Training-zone colours, easy to hard: grey, blue, green, yellow, orange,
/// red, purple — Coggan's seven power zones use all of them; five heart rate
/// zones skip yellow and purple.
const List<Color> _bkZones7 = [
  Color(0xFF8E99A4),
  Color(0xFF3B82C4),
  Color(0xFF2FA36B),
  Color(0xFFE5B300),
  Color(0xFFF08C1A),
  Color(0xFFE0413A),
  Color(0xFF8B5CF6),
];

/// Zone [index] of [count] (5 or 7) in the zone palette.
Color bkZoneColor(int index, int count) =>
    count == 5 ? _bkZones7[const [0, 1, 2, 4, 5][index.clamp(0, 4)]] : _bkZones7[index.clamp(0, _bkZones7.length - 1)];

/// Text on a zone colour: near-black on the light ones (yellow), else white.
Color bkOnZoneColor(Color zone) => zone.computeLuminance() > 0.45 ? const Color(0xFF1C1C1F) : const Color(0xFFFFFFFF);
