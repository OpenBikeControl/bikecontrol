import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/overlay/overlay_primary_control.dart';
import 'package:bike_control/services/overlay/desktop_overlay_window.dart';
import 'package:bike_control/services/overlay/overlay_definition_binding.dart';
import 'package:bike_control/services/overlay/overlay_display_placement.dart';
import 'package:bike_control/services/overlay/overlay_scale.dart';
import 'package:bike_control/services/overlay/overlay_bike_gear.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/overlay/trainer_overlay_controller.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:flutter/foundation.dart';
import 'package:multi_window_native/multi_window_native.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// Desktop trainer overlay controller.
///
/// Uses `multi_window_native` (MultiWindowNative.createWindow /
/// notifyAllWindows / registerListener) on macOS and Windows, and on Linux
/// through the runner's own handler for the same channel.
class DesktopOverlayController implements TrainerOverlayController {
  static const _minPushIntervalMs = 100; // ~10 Hz

  final ValueNotifier<bool> _showing = ValueNotifier(false);
  @override
  ValueListenable<bool> get isShowing => _showing;

  late final OverlayDefinitionBinding _binding = OverlayDefinitionBinding(
    onChange: _onChange,
    onSwap: () => _push(force: true),
    extra: [core.zoneMode, core.zoneMode.status],
  );
  Set<OverlayField> _fields = {OverlayField.power, OverlayField.cadence};

  Timer? _pushDebounce;
  TrainerOverlayState? _lastPushed;
  DateTime _lastPushAt = DateTime.fromMillisecondsSinceEpoch(0);

  // ---------------------------------------------------------------------------
  // State (multi_window_native)
  // ---------------------------------------------------------------------------

  /// Sub-window id reported back via [kOverlayReadyMethod].
  int? _overlayWindowId;

  /// Listener ids returned by `registerListener`, used to clean up on hide.
  final List<({String method, String id})> _listenerIds = [];

  /// Sends the overlay the displays whenever they change while it is open.
  /// Started on the first show and left running: screen_retriever never
  /// cancels its event subscription when the last listener goes, so stopping
  /// and starting again would stack subscriptions. [_sendDisplays] does
  /// nothing while the overlay is hidden.
  late final OverlayDisplayReporter _displayReporter = OverlayDisplayReporter(_sendDisplays);

  // ---------------------------------------------------------------------------
  // TrainerOverlayController interface
  // ---------------------------------------------------------------------------

  @override
  Future<OverlayShowResult> show(
    FitnessBikeDefinition def,
    Set<OverlayField> fields, {
    LiveDefinition? liveDef,
  }) async {
    if (_showing.value) {
      _binding.attach(def, live: liveDef);
      _push(force: true);
      return const OverlayShowResult.ok();
    }
    return _showOverlay(def, fields, liveDef);
  }

  @override
  Future<void> hide() async {
    await _hideOverlay();
  }

  @override
  void updateFields(Set<OverlayField> fields) {
    _fields = fields;
    _push(force: true);
  }

  @override
  void updateOpacity(double opacity) {
    // Only meaningful while the sub-window is live; the value the overlay opens
    // with is carried in `argsJson` at creation, so a no-op here when hidden is
    // correct — the next show() will pick up the persisted setting.
    if (!_showing.value) return;
    final id = _overlayWindowId;
    () async {
      try {
        await MultiWindowNative.notifyAllWindows(kOverlayOpacityMethod, {
          if (id != null) 'windowId': id,
          'opacity': opacity,
        });
      } catch (e, s) {
        recordError(e, s, context: 'overlay.controller.updateOpacity');
      }
    }();
  }

  @override
  void updateScale(double scale) {
    // As with opacity: the size the overlay opens with travels in `argsJson`.
    if (!_showing.value) return;
    final id = _overlayWindowId;
    () async {
      try {
        await MultiWindowNative.notifyAllWindows(kOverlayScaleMethod, {
          if (id != null) 'windowId': id,
          'scale': clampOverlayScale(scale),
        });
      } catch (e, s) {
        recordError(e, s, context: 'overlay.controller.updateScale');
      }
    }();
  }

  @override
  Future<void> reassert() async {
    // The desktop sub-window handles fullscreen elevation natively (statusBar
    // level + fullScreenAuxiliary in MainFlutterWindow), so there is no
    // add-order z-stacking to re-assert here.
  }

  // ---------------------------------------------------------------------------
  // Implementation (multi_window_native)
  // ---------------------------------------------------------------------------

  Future<OverlayShowResult> _showOverlay(
    FitnessBikeDefinition def,
    Set<OverlayField> fields,
    LiveDefinition? liveDef,
  ) async {
    // The overlay moves itself back onto one of these if the saved position is
    // off them all; its own engine can't read the displays on Windows.
    final displays = await readDisplayRects();
    // Another show() may have opened the overlay meanwhile.
    if (_showing.value) return show(def, fields, liveDef: liveDef);

    _registerListeners();

    final saved = core.settings.getOverlayPosition();
    final argsJson = encodeOverlayLaunchArgs(
      position: saved,
      opacity: core.settings.getOverlayOpacity(),
      scale: core.settings.getOverlayScale(),
      displays: displays,
    );

    try {
      // Args layout matches the multi_window_native convention:
      //   [routeName, argsJson, themeMode]
      MultiWindowNative.createWindow([
        'trainer-overlay',
        argsJson,
        // The main app follows the system brightness, and so does the overlay.
        PlatformDispatcher.instance.platformBrightness == Brightness.dark ? 'dark' : 'light',
      ]);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.controller.createWindow');
      _unregisterListeners();
      return OverlayShowResult.fail(
        OverlayShowFailure.unknown,
        message: 'Failed to open overlay window: $e',
      );
    }

    _fields = fields;
    _binding.attach(def, live: liveDef);
    _displayReporter.start();
    _showing.value = true;
    // Initial push happens on the kOverlayReadyMethod handler, once the
    // sub-engine has registered its kStateMethod listener.
    return const OverlayShowResult.ok();
  }

  Future<void> _hideOverlay() async {
    _binding.detach();
    _pushDebounce?.cancel();
    _pushDebounce = null;
    _lastPushed = null;

    final id = _overlayWindowId;
    if (id != null) {
      try {
        await MultiWindowNative.closeWindow(
          isMainWindow: false,
          windowId: id.toString(),
        );
      } catch (e, s) {
        recordError(e, s, context: 'overlay.controller.hide.closeWindow');
      }
      _overlayWindowId = null;
    }

    _unregisterListeners();
    _showing.value = false;
  }

  void _registerListeners() {
    _unregisterListeners();

    _listenerIds.add((
      method: kOverlayReadyMethod,
      id: MultiWindowNative.registerListener(kOverlayReadyMethod, (call) async {
        try {
          final m = _asMap(call.arguments);
          final wid = (m['windowId'] as num?)?.toInt();
          if (wid != null) _overlayWindowId = wid;
        } catch (e, s) {
          recordError(e, s, context: 'overlay.controller.ready.decode');
        }
        // The sub-engine has just registered its kStateMethod listener.
        // Push the current state now — the original `_push(force: true)`
        // from show() races the engine boot and is dropped.
        _push(force: true);
      }),
    ));

    _listenerIds.add((
      method: kOverlayActionMethod,
      id: MultiWindowNative.registerListener(kOverlayActionMethod, (call) async {
        try {
          final m = _asMap(call.arguments);
          final action = m['action'];
          if (action is! String) return;
          // The binding follows the trainer onto the definition each
          // reconnect builds, so this is never a stale one.
          final live = _binding.current;
          if (live == null) return;
          switch (action) {
            case 'zoneRelease':
              core.zoneMode.release();
              break;
            case 'toggleMode':
              if (live.trainerMode.value == TrainerMode.ergMode) {
                live.exitErgMode();
              } else {
                live.enterManualErg();
              }
              break;
            case 'primaryDecrement':
              _adjustPrimary(live, increment: false);
              break;
            case 'primaryIncrement':
              _adjustPrimary(live, increment: true);
              break;
          }
        } catch (e, s) {
          recordError(e, s, context: 'overlay.controller.action.dispatch');
        }
      }),
    ));

    _listenerIds.add((
      method: kOverlayPositionMethod,
      id: MultiWindowNative.registerListener(kOverlayPositionMethod, (call) async {
        try {
          final m = _asMap(call.arguments);
          await core.settings.setOverlayPosition(
            Offset(
              (m['x'] as num).toDouble(),
              (m['y'] as num).toDouble(),
            ),
          );
        } catch (e, s) {
          recordError(e, s, context: 'overlay.controller.positionChanged');
        }
      }),
    ));

    // The rider resized the overlay window itself (its corner or frame):
    // keep the size for the next show and for the settings slider.
    _listenerIds.add((
      method: kOverlayScaleChangedMethod,
      id: MultiWindowNative.registerListener(kOverlayScaleChangedMethod, (call) async {
        try {
          final m = _asMap(call.arguments);
          final scale = (m['scale'] as num?)?.toDouble();
          if (scale != null) await core.settings.setOverlayScale(scale);
        } catch (e, s) {
          recordError(e, s, context: 'overlay.controller.scaleChanged');
        }
      }),
    ));

    _listenerIds.add((
      method: kOverlayClosedMethod,
      id: MultiWindowNative.registerListener(kOverlayClosedMethod, (call) async {
        // The sub-window closed itself (user clicked the traffic-light close
        // button). Clean up local state without trying to close it again.
        _cleanupAfterClose();
      }),
    ));
  }

  /// Cleanup that mirrors `_hideOverlay()` but skips `MultiWindowNative.closeWindow`
  /// — used when the sub-window closed itself.
  void _cleanupAfterClose() {
    if (!_showing.value) return;
    _binding.detach();
    _pushDebounce?.cancel();
    _pushDebounce = null;
    _lastPushed = null;
    _overlayWindowId = null;
    _unregisterListeners();
    _showing.value = false;
  }

  void _unregisterListeners() {
    for (final e in _listenerIds) {
      MultiWindowNative.unregisterListener(methodName: e.method, id: e.id);
    }
    _listenerIds.clear();
  }

  void _sendDisplays(List<Rect> displays) {
    if (!_showing.value) return;
    final id = _overlayWindowId;
    () async {
      try {
        await MultiWindowNative.notifyAllWindows(
          kOverlayDisplaysMethod,
          jsonEncode({
            if (id != null) 'windowId': id,
            'displays': encodeDisplayRects(displays),
          }),
        );
      } catch (e, s) {
        recordError(e, s, context: 'overlay.controller.displays.push');
      }
    }();
  }

  Future<void> _pushOverlay(TrainerOverlayState s) async {
    try {
      await MultiWindowNative.notifyAllWindows(
        kStateMethod,
        jsonEncode(s.toJson()),
      );
    } catch (e, stack) {
      recordError(e, stack, context: 'overlay.controller.state.push');
    }
  }

  // ---------------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------------

  Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is String) return jsonDecode(raw) as Map<String, dynamic>;
    return Map<String, dynamic>.from(raw as Map);
  }

  /// Shift a gear (SIM mode) or step the ERG target power (see ErgPowerStepping).
  void _adjustPrimary(FitnessBikeDefinition def, {required bool increment}) =>
      adjustOverlayPrimary(def, increment: increment, zone: core.zoneMode);

  void _onChange() {
    final now = DateTime.now();
    final elapsed = now.difference(_lastPushAt).inMilliseconds;
    if (elapsed >= _minPushIntervalMs) {
      _push();
      return;
    }
    _pushDebounce ??= Timer(
      Duration(milliseconds: _minPushIntervalMs - elapsed),
      () {
        _pushDebounce = null;
        _push();
      },
    );
  }

  Future<void> _push({bool force = false}) async {
    final def = _binding.current;
    if (def == null) return;
    final s = TrainerOverlayState(
      gear: def.currentGear.value,
      maxGear: def.maxGear,
      gearRatio: def.gearRatio.value,
      mode: def.trainerMode.value,
      powerW: def.powerW.value,
      cadenceRpm: def.cadenceRpm.value,
      ergTargetW: def.ergTargetPower.value,
      ergTargetPct: def.ergTargetPercent,
      fields: _fields,
      frontShiftEnabled: def.frontShiftEnabled,
      frontPosition: def.frontPosition,
      zone: core.zoneMode.config.enabled ? core.zoneMode.status.value : const ZoneModeStatus.off(),
      trainerGear: trainerGearLabel(def),
      bikeGear: overlayBikeGear(def, _fields),
      wattsPerKg: wattsPerKgFor(powerW: def.powerW.value, riderWeightKg: def.riderWeightKg.value, fields: _fields),
    );
    if (!force && s == _lastPushed) return;
    _lastPushed = s;
    _lastPushAt = DateTime.now();
    await _pushOverlay(s);
  }
}
