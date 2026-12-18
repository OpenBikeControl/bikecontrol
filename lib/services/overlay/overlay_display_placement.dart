import 'dart:math';
import 'dart:ui';

import 'package:bike_control/main.dart' show recordError;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart' as wm;

/// How much of the overlay, per axis, has to stay on a display for the rider to
/// still be able to grab it.
const double _minReachableExtent = 40;

/// Where [window] has to move to be reachable on one of [displays], or null when
/// it already is. It goes to the nearest display, as close to where it was as
/// fits, and an overlay pushed partly off a screen by the rider stays put.
///
/// All rects share the coordinate space of `window_manager`'s bounds and
/// `screen_retriever`'s visible areas.
Offset? overlayPositionOnDisplays(Rect window, List<Rect> displays) {
  if (displays.isEmpty) return null;

  final reachable = displays.any((display) {
    final overlap = display.intersect(window);
    return overlap.width >= min(_minReachableExtent, window.width) &&
        overlap.height >= min(_minReachableExtent, window.height);
  });
  if (reachable) return null;

  Offset closestPoint(Rect display) => Offset(
    window.center.dx.clamp(display.left, display.right),
    window.center.dy.clamp(display.top, display.bottom),
  );
  double distance(Rect display) => (closestPoint(display) - window.center).distanceSquared;
  final nearest = displays.reduce((a, b) => distance(b) < distance(a) ? b : a);

  return Offset(
    max(nearest.left, min(window.left, nearest.right - window.width)),
    max(nearest.top, min(window.top, nearest.bottom - window.height)),
  );
}

/// The displays' visible areas (without the taskbar, dock or menu bar).
List<Rect> displayRects(List<Display> displays) => [
  for (final display in displays) (display.visiblePosition ?? Offset.zero) & (display.visibleSize ?? display.size),
];

/// Reads the visible area of every connected display, or nothing when that
/// fails. Only in the main window: the overlay window's engine has no
/// screen_retriever on Windows.
Future<List<Rect>> readDisplayRects() async {
  try {
    return displayRects(await screenRetriever.getAllDisplays());
  } catch (e, s) {
    recordError(e, s, context: 'overlay.displays.read');
    return const [];
  }
}

/// [rects] as plain numbers, to cross from the main window to the overlay.
List<List<double>> encodeDisplayRects(List<Rect> rects) => [
  for (final r in rects) [r.left, r.top, r.width, r.height],
];

/// Reads back what [encodeDisplayRects] wrote; null when [raw] isn't that.
List<Rect>? decodeDisplayRects(Object? raw) {
  if (raw is! List) return null;
  try {
    return [
      for (final r in raw)
        Rect.fromLTWH(
          ((r as List)[0] as num).toDouble(),
          (r[1] as num).toDouble(),
          (r[2] as num).toDouble(),
          (r[3] as num).toDouble(),
        ),
    ];
  } catch (e, s) {
    recordError(e, s, context: 'overlay.displays.decode');
    return null;
  }
}

/// Keeps the desktop overlay window on a connected display: a window left on a
/// display that is gone is invisible and can't be dragged back.
///
/// Runs in the overlay window, with the displays the main window read and sent
/// over (see [OverlayDisplayReporter]): the overlay's own engine can't read
/// them on Windows.
class OverlayDisplayWatcher {
  OverlayDisplayWatcher({List<Rect> displays = const []}) : _displays = displays;

  List<Rect> _displays;

  /// The main window saw the displays change: move the overlay if it's left
  /// off all of them.
  Future<void> updateDisplays(List<Rect> displays) {
    _displays = displays;
    return ensureVisible();
  }

  /// Moves the overlay onto a connected display if it isn't on one.
  Future<void> ensureVisible() async {
    try {
      final bounds = await wm.windowManager.getBounds();
      final position = overlayPositionOnDisplays(bounds, _displays);
      if (position != null) await wm.windowManager.setPosition(position);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.window.ensureVisible');
    }
  }
}

/// Watches the displays from the main window while the overlay is open and
/// hands each change to [onChange], which sends it to the overlay.
class OverlayDisplayReporter with ScreenListener {
  OverlayDisplayReporter(this.onChange);

  final void Function(List<Rect> displays) onChange;

  bool _listening = false;

  void start() {
    if (_listening) return;
    _listening = true;
    screenRetriever.addListener(this);
  }

  void stop() {
    if (!_listening) return;
    _listening = false;
    screenRetriever.removeListener(this);
  }

  @override
  void onScreenEvent(String eventName) {
    () async {
      final displays = await readDisplayRects();
      // Nothing read is no news: the overlay keeps the displays it has.
      if (displays.isNotEmpty) onChange(displays);
    }();
  }
}
