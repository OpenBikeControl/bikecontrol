import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/overlay/overlay_display_placement.dart';
import 'package:bike_control/services/overlay/overlay_scale.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/widgets/overlay/overlay_app.dart';
import 'package:bike_control/widgets/overlay/overlay_window_fit.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter/foundation.dart';
import 'package:multi_window_native/multi_window_native.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:window_manager/window_manager.dart' as wm;

// ---------------------------------------------------------------------------
// multi_window_native method-name constants.
// ---------------------------------------------------------------------------

/// Method names broadcast between main and overlay windows via
/// `MultiWindowNative.notifyAllWindows` / `registerListener`.
const String kStateMethod = 'trainerOverlay.state';
const String kOverlayActionMethod = 'trainerOverlay.action';
const String kOverlayReadyMethod = 'trainerOverlay.ready';
const String kOverlayPositionMethod = 'trainerOverlay.positionChanged';
const String kOverlayClosedMethod = 'trainerOverlay.closed';
const String kOverlayOpacityMethod = 'trainerOverlay.opacity';

/// Main → overlay: the settings slider moved the overlay's size.
const String kOverlayScaleMethod = 'trainerOverlay.scale';

/// Overlay → main: the rider resized the overlay window itself; main keeps
/// the size.
const String kOverlayScaleChangedMethod = 'trainerOverlay.scaleChanged';

/// Main → overlay: the displays changed; carries their visible areas. The
/// overlay's own engine can't read them on Windows.
const String kOverlayDisplaysMethod = 'trainerOverlay.displays';

// ---------------------------------------------------------------------------
// Top-level dispatcher: called from main() in the sub-window engine.
// ---------------------------------------------------------------------------

/// Entry point for the overlay sub-window process.
///
/// Called from [main] when `args.contains(kTrainerOverlayRoute)` on both
/// macOS and Windows (multi_window_native on both platforms).
/// [windowId] is the value from `wm.windowManager.getId()`.
Future<void> runDesktopOverlayWindow(
  int windowId,
  List<String> args,
) async {
  await _runOverlay(windowId, args);
}

// ---------------------------------------------------------------------------
// Shared implementation (multi_window_native)
// ---------------------------------------------------------------------------

Future<void> _runOverlay(int windowId, List<String> args) async {
  // The persisted position, opacity and size, if main sent them.
  final launch = decodeOverlayLaunchArgs(args);
  final sizing = _OverlaySizing(windowId, clampOverlayScale(launch.scale ?? 1.0));
  // Apply individual window settings rather than going through
  // `waitUntilReadyToShow(WindowOptions(...))`. WindowOptions tries to do
  // several things at once (size + titleBarStyle + backgroundColor + ...);
  // on Windows that wedges the sub-window's render surface. Apply settings
  // one at a time post-engine-boot, matching the package example's pattern.
  try {
    await wm.windowManager.setAlwaysOnTop(true);
    // As wide as what it shows, sized around the gear numeral at the rider's
    // text size (never the other way round). This is the first guess; the
    // overlay refits itself once it has drawn and whenever the fields change
    // (see [OverlayWindowFit]).
    final textScaler = TextScaler.linear(WidgetsBinding.instance.platformDispatcher.textScaleFactor);
    final scale = sizing.scale.value;
    await _fitWindow(
      TrainerOverlayView.fitWindowSize(state: _emptyState(), textScaler: textScaler, scale: scale),
      scale: scale,
    );
    await wm.windowManager.setHasShadow(false);
    if (Platform.isMacOS) {
      await wm.windowManager.setVisibleOnAllWorkspaces(
        true,
        visibleOnFullScreen: true,
      );
    }
  } catch (e, s) {
    recordError(e, s, context: 'overlay.window.setup');
  }

  final state = ValueNotifier<TrainerOverlayState>(_emptyState());

  final stateListenerId = MultiWindowNative.registerListener(kStateMethod, (call) async {
    try {
      final raw = call.arguments;
      final Map<String, dynamic> json = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      state.value = TrainerOverlayState.fromJson(json);
      // When BikeControl loses focus and regains it on the MAIN window, the
      // overlay sub-window's engine stops scheduling frames automatically.
      WidgetsBinding.instance.scheduleForcedFrame();
    } catch (e, s) {
      recordError(e, s, context: 'overlay.state.decode');
    }
  });

  // Restore the persisted position and opacity.
  final initialPosition = launch.position;
  final initialOpacity = launch.opacity;
  if (initialPosition != null) {
    await wm.windowManager.setPosition(initialPosition);
  }
  // The saved position may be on a display that has since been disconnected,
  // and a display can also go away while the overlay is open. Main reads the
  // displays and sends them, at launch and on every change.
  final displayWatcher = OverlayDisplayWatcher(displays: launch.displays ?? const []);
  await displayWatcher.ensureVisible();
  final displaysListenerId = MultiWindowNative.registerListener(kOverlayDisplaysMethod, (call) async {
    try {
      final raw = call.arguments;
      final Map<String, dynamic> m = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      final displays = decodeDisplayRects(m['displays']);
      if (displays != null) await displayWatcher.updateDisplays(displays);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.displays.apply');
    }
  });
  if (initialOpacity != null) {
    try {
      await wm.windowManager.setOpacity(_clampOpacity(initialOpacity));
    } catch (e, s) {
      recordError(e, s, context: 'overlay.window.opacity.initial');
    }
  }

  // Live opacity updates while the overlay is open (the settings slider). The
  // value the window opens with arrives via argsJson above; this handles the
  // user dragging the slider afterwards. Applies the native window alpha only —
  // no Flutter repaint needed, so unlike the state listener it skips
  // scheduleForcedFrame.
  final opacityListenerId = MultiWindowNative.registerListener(kOverlayOpacityMethod, (call) async {
    try {
      final raw = call.arguments;
      final Map<String, dynamic> m = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      final o = (m['opacity'] as num?)?.toDouble();
      if (o != null) {
        await wm.windowManager.setOpacity(_clampOpacity(o));
      }
    } catch (e, s) {
      recordError(e, s, context: 'overlay.opacity.apply');
    }
  });

  // Live size updates from the settings slider. The overlay refits its
  // window around the new size (see [OverlayWindowFit]).
  final scaleListenerId = MultiWindowNative.registerListener(kOverlayScaleMethod, (call) async {
    try {
      final raw = call.arguments;
      final Map<String, dynamic> m = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      final scale = (m['scale'] as num?)?.toDouble();
      if (scale != null) {
        sizing.scale.value = clampOverlayScale(scale);
        WidgetsBinding.instance.scheduleForcedFrame();
      }
    } catch (e, s) {
      recordError(e, s, context: 'overlay.scale.apply');
    }
  });

  final overlayListener = _OverlayWindowListener(
    windowId,
    stateListenerId,
    opacityListenerId,
    scaleListenerId,
    displaysListenerId,
    sizing,
  );
  wm.windowManager.addListener(overlayListener);

  runApp(
    _OverlayApp(
      state: state,
      sizing: sizing,
      onModeToggle: () {
        try {
          MultiWindowNative.notifyAllWindows(kOverlayActionMethod, {
            'windowId': windowId,
            'action': 'toggleMode',
          });
        } catch (e, s) {
          recordError(e, s, context: 'overlay.action.toggleMode');
        }
      },
      onZoneRelease: () {
        try {
          MultiWindowNative.notifyAllWindows(kOverlayActionMethod, {
            'windowId': windowId,
            'action': 'zoneRelease',
          });
        } catch (e, s) {
          recordError(e, s, context: 'overlay.action.zoneRelease');
        }
      },
      onPrimaryDecrement: () {
        try {
          MultiWindowNative.notifyAllWindows(kOverlayActionMethod, {
            'windowId': windowId,
            'action': 'primaryDecrement',
          });
        } catch (e, s) {
          recordError(e, s, context: 'overlay.action.primaryDecrement');
        }
      },
      onPrimaryIncrement: () {
        try {
          MultiWindowNative.notifyAllWindows(kOverlayActionMethod, {
            'windowId': windowId,
            'action': 'primaryIncrement',
          });
        } catch (e, s) {
          recordError(e, s, context: 'overlay.action.primaryIncrement');
        }
      },
    ),
  );

  // Tell main we're alive.
  await MultiWindowNative.notifyAllWindows(kOverlayReadyMethod, {
    'windowId': windowId,
  });

  // Required by the package to avoid black-screen on macOS.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await WidgetsBinding.instance.endOfFrame;
    await MultiWindowNative.notifyUiRendered();
  });
}

class _OverlayWindowListener extends wm.WindowListener {
  final int _windowId;
  final String _stateListenerId;
  final String _opacityListenerId;
  final String _scaleListenerId;
  final String _displaysListenerId;
  final _OverlaySizing _sizing;
  _OverlayWindowListener(
    this._windowId,
    this._stateListenerId,
    this._opacityListenerId,
    this._scaleListenerId,
    this._displaysListenerId,
    this._sizing,
  );

  /// The rider finished resizing the window by its edge or corner (Windows'
  /// frame; macOS where the borderless panel allows it). Only a rider's drag
  /// ends here, never our own setSize. The size becomes the overlay's scale,
  /// and the window snaps to the card's proportions at that scale.
  @override
  void onWindowResized() {
    () async {
      try {
        // The window's own size, less the frame the platform draws around
        // the content (the Windows border and caption; none on macOS).
        final outer = await wm.windowManager.getSize();
        _sizing.riderResizedTo(
          Size(outer.width - _windowFrame.width, outer.height - _windowFrame.height),
        );
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.resized');
      }
    }();
  }

  @override
  void onWindowMoved() {
    _reportPosition(context: 'overlay.window.moved');
  }

  /// Sends the window's position to main, which saves it for the next show.
  Future<void> _reportPosition({required String context}) async {
    try {
      final pos = await wm.windowManager.getPosition();
      await MultiWindowNative.notifyAllWindows(kOverlayPositionMethod, {
        'windowId': _windowId,
        'x': pos.dx,
        'y': pos.dy,
      });
    } catch (e, s) {
      recordError(e, s, context: context);
    }
  }

  /// User clicked the close button (or otherwise closed the window
  /// externally). Tell main to mark the overlay as no longer showing,
  /// drop our state-listener registration, then notify the package to
  /// deregister this engine.
  @override
  void onWindowClose() {
    () async {
      // Once more on the way out, in case a move was not reported.
      await _reportPosition(context: 'overlay.window.close.position');
      try {
        await MultiWindowNative.notifyAllWindows(kOverlayClosedMethod, {
          'windowId': _windowId,
        });
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.close.notifyClosed');
      }
      try {
        MultiWindowNative.unregisterListener(
          methodName: kStateMethod,
          id: _stateListenerId,
        );
        MultiWindowNative.unregisterListener(
          methodName: kOverlayOpacityMethod,
          id: _opacityListenerId,
        );
        MultiWindowNative.unregisterListener(
          methodName: kOverlayScaleMethod,
          id: _scaleListenerId,
        );
        MultiWindowNative.unregisterListener(
          methodName: kOverlayDisplaysMethod,
          id: _displaysListenerId,
        );
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.close.unregisterListener');
      }
      try {
        wm.windowManager.removeListener(this);
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.close.removeListener');
      }
      try {
        await MultiWindowNative.closeWindow(
          isMainWindow: false,
          windowId: _windowId.toString(),
        );
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.close.closeWindow');
      }
    }();
  }
}

// ---------------------------------------------------------------------------
// Shared UI widget
// ---------------------------------------------------------------------------

/// Resizes the overlay window so its content is [content], drawn at [scale]:
/// the limits first, so a window that gets narrower isn't held at its old
/// width. The limits are the card at the smallest and largest overlay size,
/// so the rider can resize the window by its frame within them (Windows)
/// and nothing below keeps a smaller size from being set.
///
/// The same on macOS and Windows. window_manager sizes the whole window, so
/// whatever frame the platform draws around the content (none on macOS's
/// borderless panel; the border and caption of the Windows overlay window)
/// is measured — the window's size less the Flutter view's — and added.
/// The frame around the content [_fitWindow] last measured.
Size _windowFrame = Size.zero;

///
/// While the rider drags the resize grip the window is resized many times a
/// second and the Flutter view lags behind it, so [measureFrame] is off then
/// and the frame measured before is kept.
Future<void> _fitWindow(Size content, {required double scale, bool measureFrame = true}) async {
  var frame = _windowFrame;
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  if (measureFrame && view != null && !view.physicalSize.isEmpty) {
    final inner = view.physicalSize / view.devicePixelRatio;
    final outer = await wm.windowManager.getSize();
    frame = Size(
      (outer.width - inner.width).clamp(0, 64).toDouble(),
      (outer.height - inner.height).clamp(0, 96).toDouble(),
    );
  }
  _windowFrame = frame;
  final size = Size(content.width + frame.width, content.height + frame.height);
  final base = content / scale;
  // A couple of pixels' slack each way, so rounding never pins the window.
  await wm.windowManager.setMinimumSize(
    Size(
      (base.width * kMinOverlayScale + frame.width - 2).floorToDouble(),
      (base.height * kMinOverlayScale + frame.height - 2).floorToDouble(),
    ),
  );
  await wm.windowManager.setMaximumSize(
    Size(
      (base.width * kMaxOverlayScale + frame.width + 2).ceilToDouble(),
      (base.height * kMaxOverlayScale + frame.height + 2).ceilToDouble(),
    ),
  );
  await wm.windowManager.setSize(size);
}

/// The JSON payload main passes the overlay sub-window when it opens it: the
/// persisted position, opacity and size, and the displays' visible areas.
/// Read back by [decodeOverlayLaunchArgs].
String encodeOverlayLaunchArgs({
  Offset? position,
  required double opacity,
  required double scale,
  List<Rect> displays = const [],
}) => jsonEncode({
  if (position != null) ...{'x': position.dx, 'y': position.dy},
  'opacity': opacity,
  'scale': scale,
  if (displays.isNotEmpty) 'displays': encodeDisplayRects(displays),
});

/// Finds the JSON payload main passed to the overlay sub-window and decodes
/// the persisted position, opacity, size and the displays from it.
///
/// Where the payload sits in [args] depends on the platform: macOS passes
/// (routeName, theme, argsJson), while the Windows runner builds the list by
/// walking the createWindow argument map, which is sorted by key, so argsJson
/// comes first. Every argument is scanned and the payload found by content.
@visibleForTesting
({Offset? position, double? opacity, double? scale, List<Rect>? displays}) decodeOverlayLaunchArgs(List<String> args) {
  for (final raw in args) {
    if (!raw.startsWith('{')) continue;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final x = (m['x'] as num?)?.toDouble();
      final y = (m['y'] as num?)?.toDouble();
      return (
        position: x != null && y != null ? Offset(x, y) : null,
        opacity: (m['opacity'] as num?)?.toDouble(),
        scale: (m['scale'] as num?)?.toDouble(),
        displays: decodeDisplayRects(m['displays']),
      );
    } catch (e, s) {
      recordError(e, s, context: 'overlay.launchArgs.decode');
    }
  }
  return (position: null, opacity: null, scale: null, displays: null);
}

/// Guards the native `setOpacity` call against an out-of-range value arriving
/// over the cross-window channel. Mirrors `Settings.minOverlayOpacity`; kept as
/// a literal here to avoid pulling the settings layer into the overlay isolate.
double _clampOpacity(double o) => o.clamp(0.2, 1.0);

TrainerOverlayState _emptyState() => const TrainerOverlayState(
  gear: 0,
  maxGear: 0,
  gearRatio: 1.0,
  mode: TrainerMode.simMode,
  powerW: null,
  cadenceRpm: null,
  ergTargetW: null,
  fields: {OverlayField.power, OverlayField.cadence},
);

/// The overlay window's size: the rider's scale and the content size the
/// window was last fitted to. Shared by the resize grip, the window's own
/// frame (see [_OverlayWindowListener.onWindowResized]) and the slider's
/// updates from main.
class _OverlaySizing {
  _OverlaySizing(this._windowId, double scale) : scale = ValueNotifier(scale);

  final int _windowId;
  final ValueNotifier<double> scale;

  /// The content size the window was last fitted to, at [scale].
  Size? fitted;

  /// Whether the rider is dragging the resize grip right now.
  bool gripDragging = false;

  /// [fitted] at scale 1.0.
  Size? get base {
    final f = fitted;
    return f == null ? null : f / scale.value;
  }

  /// Fits the window to [content] at the current scale.
  Future<void> fit(Size content) async {
    fitted = content;
    try {
      await _fitWindow(content, scale: scale.value, measureFrame: !gripDragging);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.window.fit');
    }
  }

  /// The rider dragged the window to [size] (its content): read the scale
  /// from it, apply it, and tell main to keep it.
  void riderResizedTo(Size size) {
    final base = this.base;
    if (base == null) return;
    final next = overlayScaleForSize(base: base, size: size, current: scale.value);
    if (next == scale.value) {
      // Nothing to relayout, but the window is at whatever the rider dragged
      // it to: snap it back to the card.
      final fitted = this.fitted;
      if (fitted != null) unawaited(fit(fitted));
    } else {
      scale.value = next;
      WidgetsBinding.instance.scheduleForcedFrame();
    }
    report();
  }

  /// Sends the current scale to main, which persists it.
  void report() {
    () async {
      try {
        await MultiWindowNative.notifyAllWindows(kOverlayScaleChangedMethod, {
          'windowId': _windowId,
          'scale': scale.value,
        });
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.scale.report');
      }
    }();
  }
}

class _OverlayApp extends StatelessWidget {
  final ValueListenable<TrainerOverlayState> state;
  final _OverlaySizing sizing;
  final VoidCallback? onModeToggle;
  final VoidCallback? onZoneRelease;
  final VoidCallback? onPrimaryDecrement;
  final VoidCallback? onPrimaryIncrement;

  const _OverlayApp({
    required this.state,
    required this.sizing,
    this.onModeToggle,
    this.onZoneRelease,
    this.onPrimaryDecrement,
    this.onPrimaryIncrement,
  });

  @override
  Widget build(BuildContext context) {
    // An opaque fill in the theme's card colour, the overlay's surface:
    // Windows can't do real window transparency without WS_EX_LAYERED, and
    // the overlay's opacity setting is applied to the whole window instead.
    // It used to be hard-coded white, which glared in dark mode.
    return OverlayShadcnApp(
      home: ValueListenableBuilder<double>(
        valueListenable: sizing.scale,
        builder: (context, scale, _) => OverlayWindowFit(
          state: state,
          scale: scale,
          onSize: sizing.fit,
          child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.card,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: TrainerOverlayView(
                      state: state,
                      scale: scale,
                      onModeToggle: onModeToggle,
                      onZoneRelease: onZoneRelease,
                      onDragStart: () => wm.windowManager.startDragging(),
                      onPrimaryDecrement: onPrimaryDecrement,
                      onPrimaryIncrement: onPrimaryIncrement,
                    ),
                  ),
                ),
                Positioned(right: 0, bottom: 0, child: _OverlayResizeGrip(sizing: sizing)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small grip in the window's bottom-right corner: drag it to make the
/// whole overlay bigger or smaller. Works the same on every desktop, frame or
/// no frame (the macOS panel is borderless). The window keeps its top-left
/// corner while it resizes, so the pointer's position in the window tracks
/// the drag.
class _OverlayResizeGrip extends StatefulWidget {
  const _OverlayResizeGrip({required this.sizing});

  final _OverlaySizing sizing;

  /// The grip's square, outside the card's scale so it stays a steady target.
  static const double size = 14;

  @override
  State<_OverlayResizeGrip> createState() => _OverlayResizeGripState();
}

class _OverlayResizeGripState extends State<_OverlayResizeGrip> {
  Size? _startSize;
  Size? _startBase;
  Offset? _startPointer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeDownRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) {
          widget.sizing.gripDragging = true;
          _startSize = widget.sizing.fitted;
          _startBase = widget.sizing.base;
          _startPointer = d.globalPosition;
        },
        onPanUpdate: (d) {
          final start = _startSize, base = _startBase, pointer = _startPointer;
          if (start == null || base == null || pointer == null) return;
          final delta = d.globalPosition - pointer;
          widget.sizing.scale.value = overlayScaleForSize(
            base: base,
            size: Size(start.width + delta.dx, start.height + delta.dy),
            current: widget.sizing.scale.value,
          );
        },
        onPanEnd: (_) {
          _startSize = null;
          widget.sizing.gripDragging = false;
          widget.sizing.report();
        },
        onPanCancel: () {
          _startSize = null;
          widget.sizing.gripDragging = false;
        },
        child: SizedBox.square(
          dimension: _OverlayResizeGrip.size,
          child: Icon(LucideIcons.moveDiagonal2, size: 10, color: cs.mutedForeground),
        ),
      ),
    );
  }
}
