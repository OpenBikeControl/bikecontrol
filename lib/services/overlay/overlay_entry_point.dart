import 'dart:async';
import 'dart:convert';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/overlay/android_overlay_controller.dart'
    show androidOverlayMargin, resizeAndroidOverlayWindow;
import 'package:bike_control/services/overlay/overlay_scale.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/widgets/overlay/overlay_app.dart';
import 'package:bike_control/widgets/overlay/overlay_window_fit.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Overlay-side handle to the custom Kotlin bridge that forwards action
/// requests to the main isolate. The Kotlin side
/// (OverlayActionBridge.installOverlayHandler) registers a MethodCallHandler
/// for this channel name on the overlay engine; the main side translates
/// `'push'` into an `'action'` call back to main Dart.
const _overlayActionsChannel = MethodChannel('bike_control/overlay_actions');

void runOverlayApp() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _OverlayApp());
}

class _OverlayApp extends StatefulWidget {
  const _OverlayApp();
  @override
  State<_OverlayApp> createState() => _OverlayAppState();
}

class _OverlayAppState extends State<_OverlayApp> {
  late final ValueNotifier<TrainerOverlayState> _state;

  /// The rider's overlay size, as drawn now.
  double _scale = 1.0;

  /// The size main last sent. Pushes keep carrying it until main has heard
  /// about a pinch, so only a change from main is applied — and none while a
  /// pinch is under way.
  double? _mainScale;

  /// The scale when the current pinch began, while one is under way.
  double? _pinchStart;

  /// The card's width at 100%, from the last size the window was fitted to.
  /// Measured inside the overlay's own theme, which [_fitScreen] can't reach
  /// from here; the default type is narrower, and capping with it let a pinch
  /// push the window past the screen's edge.
  double? _baseWidth;

  @override
  void initState() {
    super.initState();
    _state = ValueNotifier(_emptyState());
    FlutterOverlayWindow.overlayListener.listen(_onMessage);
  }

  void _onMessage(dynamic raw) {
    if (raw == null) return;
    try {
      final Map<String, dynamic> json = raw is String
          ? jsonDecode(raw) as Map<String, dynamic>
          : Map<String, dynamic>.from(raw as Map);
      // BasicMessageChannel echoes our own sends back; ignore action requests
      // we just dispatched to the main isolate.
      if (json.containsKey('action')) return;
      _state.value = TrainerOverlayState.fromJson(json);
      final scale = (json[kOverlayScaleKey] as num?)?.toDouble();
      if (scale != null && scale != _mainScale) {
        _mainScale = scale;
        if (_pinchStart == null && mounted) setState(() => _scale = _fitScreen(scale));
      }
    } catch (e, s) {
      // Keep last known state on decode failure.
      recordError(e, s, context: 'overlay.android.state.decode');
    }
  }

  static TrainerOverlayState _emptyState() => const TrainerOverlayState(
    gear: 0,
    maxGear: 0,
    gearRatio: 1.0,
    mode: TrainerMode.simMode,
    powerW: null,
    cadenceRpm: null,
    ergTargetW: null,
    fields: {OverlayField.power, OverlayField.cadence},
  );

  /// [scale], clamped to the range and to what fits across the phone's
  /// narrow side: the overlay window can't be wider than the screen.
  double _fitScreen(double scale) {
    final clamped = clampOverlayScale(scale);
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final display = dispatcher.displays.firstOrNull;
    if (display == null || display.size.isEmpty) return clamped;
    final screen = display.size / display.devicePixelRatio;
    final base = TrainerOverlayView.fitWindowSize(
      state: _state.value,
      drag: false,
      textScaler: TextScaler.linear(dispatcher.textScaleFactor),
    );
    final baseWidth = _baseWidth ?? base.width;
    if (baseWidth <= 0) return clamped;
    final room = (screen.shortestSide - androidOverlayMargin) / baseWidth;
    return clamped > room ? (room < kMinOverlayScale ? kMinOverlayScale : room) : clamped;
  }

  /// Two fingers on the card resize it; one finger still drags the window
  /// (natively, in flutter_overlay_window).
  void _onScaleStart(ScaleStartDetails d) {
    if (d.pointerCount < 2) return;
    _pinchStart = _scale;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final start = _pinchStart;
    if (start == null || d.pointerCount < 2) return;
    final next = _fitScreen(start * d.scale);
    if (next != _scale) setState(() => _scale = next);
  }

  void _onScaleEnd(ScaleEndDetails _) {
    final start = _pinchStart;
    _pinchStart = null;
    if (start == null || start == _scale) return;
    // Main keeps it (settings, next show); its pushes then carry it back.
    _overlayActionsChannel.invokeMethod('push', encodeOverlayScaleAction(_scale)).catchError((Object e, StackTrace s) {
      recordError(e, s, context: 'overlay.android.push.scale');
      return null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return OverlayShadcnApp(
      home: Scaffold(
        backgroundColor: const Color(0x00000000),
        child: OverlayWindowFit(
          state: _state,
          drag: false,
          scale: _scale,
          // The window follows the card, so it has no empty room beside it
          // when fields are off. resizeOverlay takes dp (showOverlay px).
          onSize: (size) {
            _baseWidth = size.width / _scale;
            unawaited(resizeAndroidOverlayWindow(size));
          },
          child: Center(
            child: GestureDetector(
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onScaleEnd: _onScaleEnd,
              child: TrainerOverlayView(
                state: _state,
                scale: _scale,
                // Mode toggle: not exposed (no pill tap on Android).
                onModeToggle: null,
                // While Zone mode holds a limit, the pill hands back to SIM.
                onZoneRelease: () {
                  _overlayActionsChannel.invokeMethod('push', 'zoneRelease').catchError((Object e, StackTrace s) {
                    recordError(e, s, context: 'overlay.android.push.zoneRelease');
                    return null;
                  });
                },
                // flutter_overlay_window provides its own dragging.
                onDragStart: null,
                // Send action requests back to the main isolate, where the
                // controller listens via `FlutterOverlayWindow.overlayListener`.
                onPrimaryDecrement: () {
                  _overlayActionsChannel.invokeMethod('push', 'primaryDecrement').catchError((Object e, StackTrace s) {
                    recordError(e, s, context: 'overlay.android.push.primaryDecrement');
                    return null;
                  });
                },
                onPrimaryIncrement: () {
                  _overlayActionsChannel.invokeMethod('push', 'primaryIncrement').catchError((Object e, StackTrace s) {
                    recordError(e, s, context: 'overlay.android.push.primaryIncrement');
                    return null;
                  });
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
