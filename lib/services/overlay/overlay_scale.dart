import 'dart:ui' show Size;

/// The rider's overlay size: one factor the whole card (numeral, labels, −/+,
/// padding) and its window grow by, on top of the system text size. Set in
/// Settings → Overlay → Size, by dragging the desktop window's corner, or by
/// pinching the Android overlay. 1.0 is the size the overlay always had.
///
/// Pure Dart with no settings or plugin imports, so the overlay's own engine
/// (the desktop sub-window, the Android overlay window) can use it.
const double kMinOverlayScale = 0.75;
const double kMaxOverlayScale = 2.5;

/// [scale] within [kMinOverlayScale]–[kMaxOverlayScale]; 1.0 for a value that
/// is not a number (it may arrive over a cross-engine channel).
double clampOverlayScale(double scale) {
  if (!scale.isFinite) return 1.0;
  return scale.clamp(kMinOverlayScale, kMaxOverlayScale).toDouble();
}

/// The scale for an overlay the rider resized to [size], where [base] is the
/// overlay's fitted size at 1.0 and [current] the scale it had.
///
/// The card keeps its proportions, so a drag that changes one edge more than
/// the other is read by the edge that moved the most (a Windows frame dragged
/// by its side edge changes the width only). Clamped to the range; an empty
/// [base] keeps [current].
double overlayScaleForSize({required Size base, required Size size, required double current}) {
  if (base.width <= 0 || base.height <= 0) return current;
  final byWidth = size.width / base.width;
  final byHeight = size.height / base.height;
  final scale = (byWidth - current).abs() >= (byHeight - current).abs() ? byWidth : byHeight;
  return clampOverlayScale(scale);
}

const String _scaleActionPrefix = 'scale:';

/// The action the Android overlay sends the main app when the rider pinched
/// it to [scale]. The overlay → main bridge carries plain strings.
String encodeOverlayScaleAction(double scale) => '$_scaleActionPrefix${scale.toStringAsFixed(3)}';

/// The scale in an action from [encodeOverlayScaleAction], or null for any
/// other action.
double? decodeOverlayScaleAction(String action) {
  if (!action.startsWith(_scaleActionPrefix)) return null;
  final value = double.tryParse(action.substring(_scaleActionPrefix.length));
  return value == null ? null : clampOverlayScale(value);
}

/// Key under which the main app sends the Android overlay its size, next to
/// the state in every push.
const String kOverlayScaleKey = 'overlayScale';
