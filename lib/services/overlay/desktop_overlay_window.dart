import 'dart:convert';
import 'dart:io' show Platform;

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/overlay/overlay_display_placement.dart';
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
    await _fitWindow(TrainerOverlayView.fitWindowSize(state: _emptyState(), textScaler: textScaler));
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

  // Restore the persisted position and opacity if main sent them.
  final launch = decodeOverlayLaunchArgs(args);
  final initialPosition = launch.position;
  final initialOpacity = launch.opacity;
  if (initialPosition != null) {
    await wm.windowManager.setPosition(initialPosition);
  }
  // The saved position may be on a display that has since been disconnected,
  // and a display can also go away while the overlay is open.
  final displayWatcher = OverlayDisplayWatcher();
  await displayWatcher.ensureVisible();
  displayWatcher.start();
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

  final overlayListener = _OverlayWindowListener(windowId, stateListenerId, opacityListenerId, displayWatcher);
  wm.windowManager.addListener(overlayListener);

  runApp(
    _OverlayApp(
      state: state,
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
  final OverlayDisplayWatcher _displayWatcher;
  _OverlayWindowListener(
    this._windowId,
    this._stateListenerId,
    this._opacityListenerId,
    this._displayWatcher,
  );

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
      } catch (e, s) {
        recordError(e, s, context: 'overlay.window.close.unregisterListener');
      }
      try {
        _displayWatcher.stop();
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

/// Resizes the overlay window so its content is [content]: the minimum
/// first, so a window that gets narrower isn't held at its old width.
///
/// The same on macOS and Windows. window_manager sizes the whole window, so
/// whatever frame the platform draws around the content (none on macOS's
/// borderless panel; the border and caption of the Windows overlay window)
/// is measured — the window's size less the Flutter view's — and added.
Future<void> _fitWindow(Size content) async {
  var frame = Size.zero;
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  if (view != null && !view.physicalSize.isEmpty) {
    final inner = view.physicalSize / view.devicePixelRatio;
    final outer = await wm.windowManager.getSize();
    frame = Size(
      (outer.width - inner.width).clamp(0, 64).toDouble(),
      (outer.height - inner.height).clamp(0, 96).toDouble(),
    );
  }
  final size = Size(content.width + frame.width, content.height + frame.height);
  await wm.windowManager.setMinimumSize(size);
  await wm.windowManager.setSize(size);
}

/// Finds the JSON payload main passed to the overlay sub-window and decodes
/// the persisted position and opacity from it.
///
/// Where the payload sits in [args] depends on the platform: macOS passes
/// (routeName, theme, argsJson), while the Windows runner builds the list by
/// walking the createWindow argument map, which is sorted by key, so argsJson
/// comes first. Every argument is scanned and the payload found by content.
@visibleForTesting
({Offset? position, double? opacity}) decodeOverlayLaunchArgs(List<String> args) {
  for (final raw in args) {
    if (!raw.startsWith('{')) continue;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final x = (m['x'] as num?)?.toDouble();
      final y = (m['y'] as num?)?.toDouble();
      return (
        position: x != null && y != null ? Offset(x, y) : null,
        opacity: (m['opacity'] as num?)?.toDouble(),
      );
    } catch (e, s) {
      recordError(e, s, context: 'overlay.launchArgs.decode');
    }
  }
  return (position: null, opacity: null);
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

class _OverlayApp extends StatelessWidget {
  final ValueListenable<TrainerOverlayState> state;
  final VoidCallback? onModeToggle;
  final VoidCallback? onZoneRelease;
  final VoidCallback? onPrimaryDecrement;
  final VoidCallback? onPrimaryIncrement;

  const _OverlayApp({
    required this.state,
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
      home: Builder(
        builder: (context) => OverlayWindowFit(
          state: state,
          onSize: (size) async {
            try {
              await _fitWindow(size);
            } catch (e, s) {
              recordError(e, s, context: 'overlay.window.fit');
            }
          },
          child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.card,
            child: Center(
              child: TrainerOverlayView(
                state: state,
                onModeToggle: onModeToggle,
                onZoneRelease: onZoneRelease,
                onDragStart: () => wm.windowManager.startDragging(),
                onPrimaryDecrement: onPrimaryDecrement,
                onPrimaryIncrement: onPrimaryIncrement,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
