import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The keyboard for typing back a mailed sign-in code: the number pad, except
/// on an iPad.
///
/// There the number pad is a small popover. Once dismissed it doesn't come
/// back while the field keeps the focus, however often the field is tapped.
/// `signed` asks for the docked full keyboard on its digits side instead.
TextInputType codeKeyboardType(BuildContext context) =>
    _isIpad(context) ? const TextInputType.numberWithOptions(signed: true) : TextInputType.number;

/// By the screen rather than the window, so a narrow Split View still counts.
bool _isIpad(BuildContext context) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
  final display = View.of(context).display;
  return display.size.shortestSide / display.devicePixelRatio >= 600;
}
