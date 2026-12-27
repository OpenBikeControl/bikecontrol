import 'package:bike_control/bluetooth/devices/elite/elite_sterzo.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:accessibility/accessibility.dart';
import 'package:bike_control/bluetooth/devices/gyroscope/gyroscope_steering.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/desktop.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/my_whoosh_emotes.dart';
import 'package:bike_control/widgets/keymap_explanation.dart';
import 'package:bike_control/widgets/ui/connection_method.dart' show ConnectionMethodType;
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PhysicalKeyboardKey, PlatformException;
import 'package:screen_retriever/screen_retriever.dart';

import '../keymap/apps/supported_app.dart';

enum SupportedMode { keyboard, touch, media }

sealed class ActionResult {
  final String message;
  final ControllerButton? button;

  /// What a shift handled by BikeControl itself did to the gear. Null for
  /// anything else, including shifts the trainer app owns.
  final ShiftCue? shiftCue;
  const ActionResult(this.message, {required this.button, this.shiftCue});
}

class Success extends ActionResult {
  /// Saved file path for results that produced a file (e.g. a screen
  /// recording). Lets the UI offer an "open folder" action.
  final String? filePath;
  const Success(super.message, {required super.button, super.shiftCue, this.filePath});
}

class NotHandled extends ActionResult {
  const NotHandled(super.message, {required super.button});
}

class Ignored extends ActionResult {
  const Ignored(super.message, {required super.button, super.shiftCue});
}

enum ErrorType {
  noKeymapSet,
  noActionAssigned,
  noConnectionMethod,
  trainerNotConnected,
  proRequired,
  deviceRegistrationNeeded,
  headwindNotConnected,
  other,
}

class Error extends ActionResult {
  final ErrorType type;
  const Error(super.message, {this.type = ErrorType.other, required super.button});
}

abstract class BaseActions {
  final List<SupportedMode> supportedModes;

  SupportedApp? _supportedApp;

  /// The profile in use. Replaced without a new [init] too, e.g. when the
  /// first key on a built-in profile copies it into a custom one.
  SupportedApp? get supportedApp => _supportedApp;

  set supportedApp(SupportedApp? app) {
    _supportedApp = app;
    if (HostPlatform.isAndroid && identical(core.actionHandler, this)) {
      core.androidHidKeys.supportedAppChanged(app);
    }
  }

  BaseActions({required this.supportedModes});

  void cleanup();

  void init(SupportedApp? supportedApp) {
    _supportedApp = supportedApp;
    debugPrint('Supported app: ${supportedApp?.name ?? "None"}');

    if (supportedApp != null) {
      final allButtons = core.connection.devices.map((e) => e.availableButtons).flatten().distinct().toList();
      supportedApp.keymap.addNewButtons(allButtons);
    }
  }

  Future<Offset> resolveTouchPosition({required KeyPair keyPair, required WindowEvent? windowInfo}) async {
    if (keyPair.touchPosition != Offset.zero) {
      // convert relative position to absolute position based on window info

      // TODO support multiple screens
      final Size displaySize;
      final double devicePixelRatio;
      if (Platform.isWindows || Platform.isLinux) {
        // Linux: the embedder reports no display size; screen_retriever gives the
        // primary monitor in logical pixels, which is what the uinput pointer expects.
        // TODO remove once https://github.com/flutter/flutter/pull/164460 is available in stable
        final display = await screenRetriever.getPrimaryDisplay();
        displaySize = display.size;
        devicePixelRatio = 1.0;
      } else {
        final display = WidgetsBinding.instance.platformDispatcher.views.first.display;
        displaySize = display.size;
        devicePixelRatio = display.devicePixelRatio;
      }

      late final Size physicalSize;
      if (this is AndroidActions) {
        if (windowInfo != null && windowInfo.packageName != 'de.jonasbark.swiftcontrol') {
          // a trainer app is in foreground, so use the always assume landscape
          physicalSize = Size(max(displaySize.width, displaySize.height), min(displaySize.width, displaySize.height));
        } else {
          // display size is already in physical pixels
          physicalSize = displaySize;
        }
      } else if (this is DesktopActions) {
        // display size is in logical pixels, convert to physical pixels
        // TODO on macOS the notch is included here, but it's not part of the usable screen area, so we should exclude it
        physicalSize = displaySize / devicePixelRatio;
      } else {
        physicalSize = displaySize;
      }

      final x = (keyPair.touchPosition.dx / 100.0) * physicalSize.width;
      final y = (keyPair.touchPosition.dy / 100.0) * physicalSize.height;

      if (kDebugMode) {
        print("Screen size: $physicalSize vs $displaySize => Touch at: $x, $y");
      }
      return Offset(x, y);
    }
    return Offset.zero;
  }

  /// True when the active trainer (the connected proxy device) has the
  /// both-shifters front-shift combo enabled in its [ShiftingConfig].
  bool get frontShiftComboEnabled {
    final proxy = core.connection.proxyDevices.where((d) => d.isConnected).firstOrNull;
    if (proxy == null) return false;
    return core.shiftingConfigs.activeFor(proxy.trainerKey).frontShiftEnabled;
  }

  // --- Both-shifters combo (coincidence-window detector) ---------------------
  // Two-device controllers (e.g. Zwift Play) deliver their two rear shifts as
  // separate performAction calls; pressing both shifters together is the SRAM
  // gesture for a front (chainring) shift. We detect the opposite shift landing
  // within a short window and additively emit a frontShift alongside the
  // (mutually cancelling) rear shifts.

  @visibleForTesting
  DateTime Function() nowFn = DateTime.now;
  static const Duration _frontShiftWindow = Duration(milliseconds: 120);
  DateTime? _lastShiftUpAt;
  DateTime? _lastShiftDownAt;

  /// Record a rear shift; return true if the OPPOSITE shift occurred within the
  /// front-shift window (→ treat as a both-shifters combo). Resets on a hit.
  @visibleForTesting
  bool noteShiftAndCheckCoincidence(InGameAction action) {
    final now = nowFn();
    if (action == InGameAction.shiftUp) {
      _lastShiftUpAt = now;
      final down = _lastShiftDownAt;
      if (down != null && now.difference(down) <= _frontShiftWindow) {
        _lastShiftUpAt = null;
        _lastShiftDownAt = null;
        return true;
      }
    } else if (action == InGameAction.shiftDown) {
      _lastShiftDownAt = now;
      final up = _lastShiftUpAt;
      if (up != null && now.difference(up) <= _frontShiftWindow) {
        _lastShiftUpAt = null;
        _lastShiftDownAt = null;
        return true;
      }
    }
    return false;
  }

  /// Whether an internally-handled trainer action — one the active
  /// [FitnessBikeDefinition] accepted, i.e. [handledInternally] — should be
  /// exempt from the daily command count.
  ///
  /// Two ways a free tester's shift earns its exemption:
  ///
  /// * [bridgeCountingDown] — the daily virtual-shifting budget is already
  ///   ticking, so the shift is being paid for out of that budget and charging
  ///   the daily command count as well would bill it twice.
  /// * [appHoldsBridge] is false — the bridge is running but no trainer app has
  ///   picked the virtual trainer up, so the shift reaches nothing. A command
  ///   that was never delivered anywhere is not a command the rider spent.
  ///
  /// Owners (Pro on this device via [isProForDevice], or the full version via
  /// [hasFullVersion]) have no daily budget to protect either way. Pure for
  /// testability; call sites pass the live values from [IAPManager],
  /// `core.bridgeUsageTracker` and the trainer's own bridge state.
  @visibleForTesting
  static bool isExemptInternalTrainerAction({
    required bool handledInternally,
    required bool isProForDevice,
    required bool hasFullVersion,
    required bool bridgeCountingDown,
    required bool appHoldsBridge,
  }) {
    if (!handledInternally) return false;
    if (isProForDevice || hasFullVersion) return false;
    return bridgeCountingDown || !appHoldsBridge;
  }

  /// Whether a press still goes through once the daily command limit is used
  /// up: a trainer action (a gear change, …) while the virtual-shifting budget
  /// is counting down. Those run on the daily virtual-shifting budget instead — see
  /// [isExemptInternalTrainerAction] — so the command limit must not cut the
  /// trial short. Pure for testability.
  @visibleForTesting
  static bool passesCommandLimit({required InGameAction? action, required bool bridgeCountingDown}) {
    if (!bridgeCountingDown) return false;
    return action != InGameAction.workoutPauseResume && trainerActions.contains(action);
  }

  /// [passesCommandLimit] for [button] pressed with [trigger], from the live
  /// keymap and virtual-shifting budget.
  bool passesCommandLimitFor(ControllerButton button, {required ButtonTrigger trigger}) {
    return passesCommandLimit(
      action: supportedApp?.keymap.getKeyPair(button, trigger: trigger)?.inGameAction,
      bridgeCountingDown: core.bridgeUsageTracker.isCountingDown,
    );
  }

  /// Reads the live entitlement / bridge state and decides whether the daily
  /// command count should be skipped for a trainer action whose [result] came
  /// back from [ProxyDevice.handleTrainerAction].
  bool _shouldSkipCommandCountFor(ActionResult result) {
    return isExemptInternalTrainerAction(
      handledInternally: result is Ignored || result is Success,
      isProForDevice: IAPManager.instance.isProEnabledForCurrentDevice,
      hasFullVersion: IAPManager.instance.isPurchased.value,
      bridgeCountingDown: core.bridgeUsageTracker.isCountingDown,
      appHoldsBridge: core.connection.proxyDevices.any((d) => d.isConnectedListenable.value),
    );
  }

  /// Dispatch [action] as if a mapped button fired it, with no physical button.
  /// Used by the both-shifters combo (this file's coincidence detector and the
  /// same-frame detector in base_device.dart) to emit a frontShift, and by the
  /// companion page's on-screen buttons, so a shift there goes through
  /// BikeControl's own virtual shifting (and its haptics) like a controller's.
  /// [source] names the stand-in button.
  Future<ActionResult> performInGameAction(InGameAction action, {String source = 'frontShiftCombo'}) async {
    final synthButton = ControllerButton(source, action: action);
    final keyPair = KeyPair(
      buttons: [synthButton],
      physicalKey: null,
      logicalKey: null,
      inGameAction: action,
    );
    // Direct path: a connected proxy trainer handles it (frontShift toggle).
    if (trainerActions.contains(action)) {
      final proxy = core.connection.proxyDevices.where((d) => d.isConnected).firstOrNull;
      if (proxy != null) {
        final result = proxy.handleTrainerAction(synthButton, action);
        if (!_shouldSkipCommandCountFor(result)) {
          await IAPManager.instance.incrementCommandCount();
        }
        if (result is Ignored || result is Success) return result;
      }
    }
    // Otherwise forward to the connected app (e.g. Zwift native SRAM combo).
    return _handleDirectConnect(keyPair, synthButton, isKeyDown: true, isKeyUp: true);
  }

  Future<ActionResult> performAction(
    ControllerButton button, {
    required bool isKeyDown,
    required bool isKeyUp,
    ButtonTrigger trigger = ButtonTrigger.singleClick,
  }) async {
    if (supportedApp == null) {
      return Error(
        AppLocalizations.current.couldNotPerformButtonnamesplitbyuppercaseNoKeymapSet(button.name.splitByUpperCase()),
        type: ErrorType.noKeymapSet,
        button: button,
      );
    }

    final keyPair = supportedApp!.keymap.getKeyPair(button, trigger: trigger);
    if (trigger == ButtonTrigger.singleClick || keyPair?.hasNoAction == false) {
      final result = await _performInOtherApp(keyPair, button, isKeyDown: isKeyDown);
      if (result is! NotHandled) return result;
    }
    if (keyPair == null || keyPair.hasNoAction) {
      // A D-pad steps through MyWhoosh's menus without being mapped first.
      if (trigger == ButtonTrigger.singleClick && ScreenActions.menuActions.contains(button.action)) {
        final result = await _performScreenAction(button.action, button, isKeyDown: isKeyDown);
        if (result is! NotHandled) return result;
      }
      return Error(
        AppLocalizations.current.noActionAssignedForButton(button.name.splitByUpperCase()),
        type: ErrorType.noActionAssigned,
        button: keyPair?.buttons.firstOrNull ?? button,
      );
    }

    // Both-shifters combo (coincidence window): two-device controllers (Play)
    // deliver each rear shift as its own performAction call. When the opposite
    // shift lands within the window, additively fire a frontShift — this does
    // NOT suppress the normal shift; the two opposite rear shifts cancel while
    // the front toggles. The same-frame case (Ride/Click) is handled at the
    // device layer (Task 8), so those never reach this detector.
    if (frontShiftComboEnabled &&
        isKeyDown &&
        (keyPair.inGameAction == InGameAction.shiftUp || keyPair.inGameAction == InGameAction.shiftDown)) {
      if (noteShiftAndCheckCoincidence(keyPair.inGameAction!)) {
        unawaited(() async {
          try {
            await performInGameAction(InGameAction.frontShift);
          } catch (e, s) {
            recordError(e, s, context: 'frontShiftCombo');
          }
        }());
      }
    }

    return _performResolved(keyPair, button, isKeyDown: isKeyDown, isKeyUp: isKeyUp, trigger: trigger);
  }

  /// Presses [keyPair] with no button mapped to it, the way a mapped button
  /// would: the companion page's on-screen buttons for what lies outside the
  /// trainer app (Headwind, incline, the trainer's ERG/SIM, music).
  Future<ActionResult> performKeyPair(
    KeyPair keyPair, {
    required bool isKeyDown,
    required bool isKeyUp,
    String source = 'companion',
  }) async {
    final button = ControllerButton(source, action: keyPair.inGameAction);
    if (keyPair.isSpecialKey) {
      final guard = proGuard(button: button, trigger: ButtonTrigger.singleClick, keyPair: keyPair);
      if (guard is! NotHandled) return guard;
      if (!isKeyDown) return Ignored('', button: button);
      return performMediaKey(keyPair.physicalKey!, button: button);
    }
    return _performResolved(
      keyPair,
      button,
      isKeyDown: isKeyDown,
      isKeyUp: isKeyUp,
      trigger: ButtonTrigger.singleClick,
    );
  }

  /// Controls whatever music is playing with a media [key]. Only platforms
  /// with [SupportedMode.media] can.
  Future<ActionResult> performMediaKey(PhysicalKeyboardKey key, {required ControllerButton button}) async =>
      Error('Music control is not available on this device', button: button);

  Future<ActionResult> _performResolved(
    KeyPair keyPair,
    ControllerButton button, {
    required bool isKeyDown,
    required bool isKeyUp,
    required ButtonTrigger trigger,
  }) async {
    // A multi-gear batch consists of complete clicks. Its physical release
    // may arrive while the first presses are still being sent.
    if (keyPair.gearsPerPress > 1) {
      if (!isKeyDown) return Ignored('', button: button);
      isKeyUp = true;
    }
    final guard = proGuard(button: button, trigger: trigger, keyPair: keyPair);
    if (guard is! NotHandled) {
      return guard;
    }

    final screenResult = await _performScreenAction(
      keyPair.inGameAction,
      button,
      value: keyPair.inGameActionValue,
      isKeyDown: isKeyDown,
    );
    if (screenResult is! NotHandled) return screenResult;

    // Handle Headwind actions
    if (keyPair.inGameAction == InGameAction.headwindSpeed ||
        keyPair.inGameAction == InGameAction.headwindSpeedInc ||
        keyPair.inGameAction == InGameAction.headwindSpeedDec ||
        keyPair.inGameAction == InGameAction.headwindSpeedCyclicInc ||
        keyPair.inGameAction == InGameAction.headwindSpeedCyclicDec ||
        keyPair.inGameAction == InGameAction.headwindHeartRateMode) {
      final headwinds = core.connection.accessories.where((h) => h.isConnected).toList();
      if (headwinds.isEmpty) {
        return Error(
          'No Headwind connected',
          type: ErrorType.headwindNotConnected,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }

      // Increment command count after successful execution
      await IAPManager.instance.incrementCommandCount();
      return await WahooKickrHeadwind.handleKeypairOnAll(headwinds, keyPair, isKeyDown: isKeyDown);
    }

    // Handle incline device (KICKR Climb / Elite Rizer) manual actions
    if (keyPair.inGameAction == InGameAction.inclineIncrease ||
        keyPair.inGameAction == InGameAction.inclineDecrease ||
        keyPair.inGameAction == InGameAction.inclineZero ||
        keyPair.inGameAction == InGameAction.inclineAutoMode) {
      final incline = core.connection.inclineDevices.where((d) => d.isConnected).firstOrNull;
      if (incline == null) {
        return Error(
          'No incline device connected',
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      final result = await incline.handleKeypair(keyPair, isKeyDown: isKeyDown);
      if (result is Success) {
        await IAPManager.instance.incrementCommandCount();
      }
      return result;
    }

    // Handle workout pause/resume — local recorder, no trainer required.
    if (keyPair.inGameAction == InGameAction.workoutPauseResume) {
      if (!isKeyDown) {
        return Ignored(
          '',
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      final recorder = core.workoutRecorder;
      if (recorder.state.value == WorkoutState.recording) {
        recorder.pause();
        await IAPManager.instance.incrementCommandCount();
        return Success(
          AppLocalizations.current.workoutPaused,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      } else if (recorder.state.value == WorkoutState.paused) {
        recorder.resume();
        await IAPManager.instance.incrementCommandCount();
        return Success(
          AppLocalizations.current.workoutResumed,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      return Ignored(
        AppLocalizations.current.noActiveWorkout,
        button: keyPair.buttons.firstOrNull ?? button,
      );
    }

    // Handle screen recording — device-level toggle, works with no trainer.
    if (keyPair.inGameAction == InGameAction.screenRecording) {
      if (!isKeyDown) {
        return Ignored('', button: keyPair.buttons.firstOrNull ?? button);
      }
      final svc = core.screenRecording;
      if (!await svc.isAvailable) {
        return Ignored(
          AppLocalizations.current.screenRecordingNotSupported,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      final result = await svc.toggle();
      if (result.ok) {
        await IAPManager.instance.incrementCommandCount();
        final stopped = !result.startedRecording;
        return Success(
          stopped ? AppLocalizations.current.screenRecordingStopped : AppLocalizations.current.screenRecordingStarted,
          button: keyPair.buttons.firstOrNull ?? button,
          // Carries the saved path so the activity log can offer "open folder".
          filePath: stopped ? result.savedPath : null,
        );
      }
      return Error(
        AppLocalizations.current.screenRecordingFailed,
        button: keyPair.buttons.firstOrNull ?? button,
      );
    }

    if (keyPair.inGameAction == InGameAction.switchApp) {
      return _switchApp(keyPair.buttons.firstOrNull ?? button, isKeyDown: isKeyDown);
    }

    // Handle phone-steering calibration — local device action, no trainer needed.
    if (keyPair.inGameAction == InGameAction.calibratePhoneSteering) {
      if (!isKeyDown) {
        return Ignored('', button: keyPair.buttons.firstOrNull ?? button);
      }
      final steering = core.connection.gyroscopeDevices.firstOrNull;
      if (steering == null) {
        return Ignored(
          AppLocalizations.current.phoneSteeringNotEnabled,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      steering.recalibrate();
      return Success(
        AppLocalizations.current.steeringRecalibrating,
        button: keyPair.buttons.firstOrNull ?? button,
      );
    }

    // Handle trainer-control actions
    if (trainerActions.contains(keyPair.inGameAction)) {
      final proxy = core.connection.proxyDevices.where((d) => d.isConnected).firstOrNull;
      if (proxy == null) {
        if (trainerOnlyActions.contains(keyPair.inGameAction)) {
          return Error(
            AppLocalizations.current.noProxyTrainerConnected,
            button: keyPair.buttons.firstOrNull ?? button,
          );
        }
      } else {
        if (!isKeyDown) {
          return Ignored(
            '',
            button: keyPair.buttons.firstOrNull ?? button,
          );
        }
        final result = proxy.handleTrainerAction(
          keyPair.buttons.firstOrNull ?? button,
          keyPair.inGameAction!,
          value: keyPair.inGameActionValue,
        );
        // Free testers changing gears on the bridge during their daily virtual-shifting
        // window don't spend their daily command budget on actions the active
        // FitnessBikeDefinition handles internally — see
        // [isExemptInternalTrainerAction].
        if (!_shouldSkipCommandCountFor(result)) {
          await IAPManager.instance.incrementCommandCount();
        }
        // Ignored e.g. when already in highest gear
        // Success when action was executed and the action should not be sent to connected trainer
        // NotHandled means the e.g. gear changes should still be sent to the trainer, so we continue with the regular flow
        if (result is Ignored || result is Success) {
          return result;
        }
      }
    }

    if (core.logic.hasNoConnectionMethod) {
      if (GyroscopeSteeringButtons.values.contains(button)) {
        return Ignored(
          'Too many messages from gyroscope steering',
          button: keyPair.buttons.firstOrNull ?? button,
        );
      } else {
        return Error(
          AppLocalizations.current.pleaseSelectAConnectionMethodFirst,
          type: ErrorType.noConnectionMethod,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
    } else if (!(await core.logic.isTrainerConnected()) &&
        !keyPair.doesNotNeedTrainerConnection &&
        // A pure trainer-app action (e.g. a virtual-shifting gear change) flows
        // on to the delivery attempt below, which produces a message naming the
        // trainer app instead of this generic one.
        !keyPair.isTrainerAppActionOnly) {
      return Error(
        AppLocalizations.current.noConnectionMethodIsConnectedOrActive,
        type: ErrorType.trainerNotConnected,
        button: keyPair.buttons.firstOrNull ?? button,
      );
    }

    final directConnectHandled = await _handleDirectConnect(keyPair, button, isKeyUp: isKeyUp, isKeyDown: isKeyDown);
    if (directConnectHandled is NotHandled) {
      // A pure trainer-app action reached here unhandled: no connected trainer
      // app accepted it (the trainer app was closed or disconnected) and it has
      // no keyboard/touch fallback. Without this it would fall through to the
      // platform keyboard path and be misreported as "no action assigned"
      // whenever local control is enabled — note `local` is itself a
      // "connected" connection that never handles in-game actions (issue #367).
      if (keyPair.isTrainerAppActionOnly) {
        final buttonName = button.name.splitByUpperCase();
        final appName = core.settings.getTrainerApp()?.name ?? supportedApp?.name ?? '';
        // Keyboard control (Local) is the only connected way to reach the app,
        // and this action has no key — e.g. Zwift's Ride On Bomb.
        if (core.logic.connectedNonLocalTrainerConnections.isEmpty && core.settings.getLocalEnabled()) {
          final trainerApp = core.settings.getTrainerApp() ?? supportedApp;
          final hasNetworkMethod =
              trainerApp != null &&
              const [
                AppConnectionMethod.zwiftMdns,
                AppConnectionMethod.rouvyMdns,
                AppConnectionMethod.obpMdns,
              ].any(trainerApp.supports);
          // A network method is set up but not connected right now: say so,
          // rather than sending the rider to set it up.
          if (core.logic.enabledNonLocalTrainerConnections.isNotEmpty) {
            return Error(
              AppLocalizations.current.trainerAppNotConnectedForButton(buttonName, appName),
              type: ErrorType.trainerNotConnected,
              button: keyPair.buttons.firstOrNull ?? button,
            );
          }
          return Error(
            hasNetworkMethod
                ? AppLocalizations.current.trainerAppNoKeyboardCommandForAction(
                    keyPair.inGameAction!.title,
                    appName,
                    AppLocalizations.current.connectDirectlyOverNetwork,
                  )
                // Only point to the network method where the app has one.
                : AppLocalizations.current.trainerAppNoKeyboardCommand(keyPair.inGameAction!.title, appName),
            type: hasNetworkMethod ? ErrorType.trainerNotConnected : ErrorType.other,
            button: keyPair.buttons.firstOrNull ?? button,
          );
        }
        // Distinguish "the app isn't connected" from "the app is connected but
        // this action isn't part of the protocol it exposes" (e.g. a D-pad
        // button with no matching command). An app-facing connection that is
        // live means the earlier NotHandled came from an unsupported action,
        // not a missing connection — so don't offer "Open connection settings".
        final appConnected = core.logic.appFacingConnections.isNotEmpty;
        return Error(
          appConnected
              ? AppLocalizations.current.trainerAppActionUnsupportedForButton(buttonName, appName)
              : AppLocalizations.current.trainerAppNotConnectedForButton(buttonName, appName),
          type: appConnected ? ErrorType.other : ErrorType.trainerNotConnected,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
      if (directConnectHandled.message.isNotEmpty) {
        core.connection.signalNotification(LogNotification(directConnectHandled.message));
      }
    } else {
      // Increment command count after successful execution
      await IAPManager.instance.incrementCommandCount();
      // The trainer app owns the gears on this path, so all we know is that
      // the press was delivered — report it on the key-down only, else a
      // press/release pair would cue twice.
      if (directConnectHandled is Success && isKeyDown) {
        if (keyPair.inGameAction == InGameAction.shiftUp) {
          unawaited(core.shiftFeedback.shifted(up: true, sourceDeviceId: button.sourceDeviceId));
        } else if (keyPair.inGameAction == InGameAction.shiftDown) {
          unawaited(core.shiftFeedback.shifted(up: false, sourceDeviceId: button.sourceDeviceId));
        }
      }
    }
    return directConnectHandled;
  }

  /// What the trainer app's program may be called on this computer.
  List<String> get _trainerAppNames {
    final app = core.settings.getTrainerApp();
    return app == null ? const [] : {app.name, app.packageName}.toList();
  }

  Future<ActionResult> _switchApp(ControllerButton button, {required bool isKeyDown}) async {
    if (!isKeyDown) return Ignored('', button: button);
    final l = AppLocalizations.current;
    if (!core.logic.showAppSwitch || !core.settings.getLocalEnabled()) {
      return Error(l.pleaseSelectAConnectionMethodFirst, type: ErrorType.noConnectionMethod, button: button);
    }
    try {
      // Its frame would stay on top of the other app.
      await core.screenActions.dispose();
      final name = await core.appSwitcher.toggle(_trainerAppNames);
      await IAPManager.instance.incrementCommandCount();
      return Success(l.switchedToApp(name), button: button);
    } on PlatformException catch (e, s) {
      final trainerApp = core.settings.getTrainerApp()?.name ?? '';
      switch (e.code) {
        case 'notRunning':
          return Error(l.switchAppNotRunning(trainerApp), button: button);
        case 'noOtherApp':
          return Error(l.switchAppNoOtherApp(trainerApp), button: button);
        default:
          recordError(e, s, context: 'switchApp');
          return Error(l.switchAppFailed, button: button);
      }
    }
  }

  /// After switching to another app, the navigation buttons work that one.
  Future<ActionResult> _performInOtherApp(
    KeyPair? keyPair,
    ControllerButton button, {
    required bool isKeyDown,
  }) async {
    if (!core.appSwitcher.away || !core.logic.showAppSwitch || !core.settings.getLocalEnabled()) {
      return NotHandled('', button: button);
    }
    try {
      final key = await core.appSwitcher.press(button, keyPair, isKeyDown: isKeyDown, trainerApp: _trainerAppNames);
      if (key == null) return NotHandled('', button: button);
      if (!isKeyDown) return Ignored('', button: button);
      await IAPManager.instance.incrementCommandCount();
      return Success(
        keyPair != null && keyPair.inGameAction == null && !keyPair.hasNoAction
            ? keyPair.label
            : (keyPair?.inGameAction ?? button.action)!.title,
        button: button,
      );
    } on PlatformException catch (e, s) {
      recordError(e, s, context: 'pressInOtherApp');
      return Error(AppLocalizations.current.switchAppFailed, button: button);
    }
  }

  /// Steering that went on to the trainer app, whose release has to follow
  /// it there, even when the menu frame came up in between.
  final Set<ControllerButton> _steeringPassedOn = {};

  /// Presses the on-screen button for [action] in MyWhoosh's window, where the
  /// rider switched that on. [NotHandled] when there is none on this screen,
  /// so the press goes on to the trainer app the usual way.
  Future<ActionResult> _performScreenAction(
    InGameAction? action,
    ControllerButton button, {
    int? value,
    required bool isKeyDown,
  }) async {
    if (!isKeyDown && _steeringPassedOn.remove(button)) return NotHandled('', button: button);
    if (action == null || !core.logic.screenActionsEnabled) return NotHandled('', button: button);
    if (!core.screenActions.handles(action)) {
      // Not for handlebars or a phone, which steer all the time.
      if (isKeyDown &&
          ScreenActions.steering.contains(action) &&
          !GyroscopeSteeringButtons.values.contains(button) &&
          !SterzoButtons.values.contains(button)) {
        _steeringPassedOn.add(button);
        unawaited(_showMenuFrame());
      }
      return NotHandled('', button: button);
    }
    if (action == InGameAction.emote && !core.logic.showEmotesOnScreen) return NotHandled('', button: button);
    // A connection that carries it is quicker, and leaves the pointer alone.
    if (ScreenActions.isForRide(action) &&
        (value == null || action.possibleValues?.contains(value) != false) &&
        !core.screenActions.menuActive &&
        core.logic.connectedTrainerConnections.any(
          (c) => c.type != ConnectionMethodType.local && c.isConnected.value && c.supportedActions.contains(action),
        )) {
      return NotHandled('', button: button);
    }
    final l = AppLocalizations.current;
    final carriedElsewhere = core.logic.connectedNonLocalTrainerConnections.any(
      (c) => c.supportedActions.contains(action),
    );
    final onlyOnScreen = ScreenActions.isForRide(action) && action != InGameAction.uturn;
    if (!isKeyDown) {
      return onlyOnScreen || core.screenActions.menuActive
          ? Ignored('', button: button)
          : NotHandled('', button: button);
    }
    if (HostPlatform.isAndroid && !core.settings.mayUseAccessibilityGestures()) {
      return Error(l.accessibilityGesturesNeedConsent, type: ErrorType.noConnectionMethod, button: button);
    }
    final ScreenOutcome outcome;
    try {
      outcome = await core.screenActions.perform(action, value: value);
    } on ScreenException catch (e, s) {
      switch (e.problem) {
        case ScreenProblem.noPermission:
          return carriedElsewhere ? NotHandled('', button: button) : Error(l.screenActionsNoPermission, button: button);
        case ScreenProblem.appNotVisible:
          // MyWhoosh may run elsewhere and take this over the network.
          return onlyOnScreen ? Error(l.screenActionsAppNotVisible, button: button) : NotHandled('', button: button);
        case ScreenProblem.captureFailed:
          recordError(e, s, context: 'screenAction');
          return Error(l.screenActionsCaptureFailed, button: button);
      }
    }
    switch (outcome) {
      case ScreenOutcome.done:
        await IAPManager.instance.incrementCommandCount();
        return Success(MyWhooshEmote.of(value)?.label ?? action.title, button: button);
      case ScreenOutcome.busy:
        return Ignored('', button: button);
      case ScreenOutcome.notHandled:
        return NotHandled('', button: button);
      case ScreenOutcome.noRide:
        return onlyOnScreen ? Error(l.screenActionsNoRide, button: button) : NotHandled('', button: button);
      case ScreenOutcome.noJunction:
        return Error(l.screenActionsNoJunction, button: button);
      case ScreenOutcome.noWorkout:
        return Error(l.screenActionsNoWorkout, button: button);
      case ScreenOutcome.noReaction:
        return Error(l.screenActionsNoReaction, button: button);
      case ScreenOutcome.nothingToSelect:
        return Error(l.screenActionsNothingToSelect, button: button);
      case ScreenOutcome.noBackButton:
        return Error(l.screenActionsNoBackButton, button: button);
    }
  }

  /// Steps through MyWhoosh's menus with a button that does something else
  /// otherwise. Null when no menu took it, so the button is free to do that.
  Future<ActionResult?> performMenuAction(InGameAction action, ControllerButton button) async {
    final wasInMenu = core.screenActions.inMenu;
    final result = await _performScreenAction(action, button, isKeyDown: true);
    if (result is NotHandled || !wasInMenu && result is! Success) return null;
    return result;
  }

  Future<void> _showMenuFrame() async {
    if (HostPlatform.isAndroid && !core.settings.mayUseAccessibilityGestures()) return;
    try {
      await core.screenActions.showMenuFrame();
    } on ScreenException {
      // Nobody asked for it: the press was steering.
    } catch (e, s) {
      recordError(e, s, context: 'menuFrame');
    }
  }

  Future<ActionResult> _handleDirectConnect(
    KeyPair keyPair,
    ControllerButton button, {
    required bool isKeyDown,
    required bool isKeyUp,
  }) async {
    if (keyPair.inGameAction != null) {
      // A shift set to more than one gear per press: the trainer app owns
      // the gears here, so it gets that many presses. Not Local: it sends
      // nothing here, its keys and taps come after this.
      final appConnections = core.logic.connectedTrainerConnections
          .where((c) => c.type != ConnectionMethodType.local)
          .toList();
      if (appConnections.isNotEmpty) {
        await pressExtraGears(
          keyPair,
          isKeyDown: isKeyDown,
          click: () async {
            for (final connection in appConnections) {
              await connection.sendAction(keyPair, isKeyDown: true, isKeyUp: true);
            }
          },
        );
      }
      final actions = <ActionResult>[];
      for (final connectedTrainer in core.logic.connectedTrainerConnections) {
        final result = await connectedTrainer.sendAction(
          keyPair,
          isKeyDown: isKeyDown,
          isKeyUp: isKeyUp,
        );
        actions.add(result);
      }
      if (actions.isNotEmpty) {
        return actions.firstOrNullWhere((e) => e is! NotHandled) ?? actions.first;
      }
    }
    return NotHandled(
      '',
      button: keyPair.buttons.firstOrNull ?? button,
    );
  }

  /// The time between the presses of a multi-gear shift, so the trainer app
  /// counts each one.
  static const Duration extraGearGap = Duration(milliseconds: 150);

  /// For a Shift Up/Down set to move more than one gear per press
  /// ([KeyPair.gearsPerPress]) where the trainer app or a key does the
  /// shifting: [click]s the extra gears, [gap] apart, on the press, before the
  /// caller sends its own press as usual. The release adds nothing.
  static Future<void> pressExtraGears(
    KeyPair keyPair, {
    required bool isKeyDown,
    required Future<void> Function() click,
    Duration gap = extraGearGap,
  }) async {
    if (!isKeyDown) return;
    for (var i = 1; i < keyPair.gearsPerPress; i++) {
      await click();
      await Future<void>.delayed(gap);
    }
  }

  ActionResult proGuard({
    required ControllerButton button,
    required ButtonTrigger trigger,
    required KeyPair keyPair,
  }) {
    if (keyPair.isProAction && !IAPManager.instance.isProEnabledForCurrentDevice) {
      if (keyPair.isSpecialKey && IAPManager.instance.hasPurchasedBefore50RVC) {
        // it's okay to allow special keys for users who purchased before the subscription model, even without an active subscription, since they already paid for the pro features
      } else if (IAPManager.instance.isProEnabled) {
        return Error(
          AppLocalizations.current.currentDeviceIsNotRegistered,
          type: ErrorType.deviceRegistrationNeeded,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      } else {
        return Error(
          AppLocalizations.current.proSubscriptionRequiredForAction,
          type: ErrorType.proRequired,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
    }

    if (!IAPManager.instance.hasActiveSubscription && supportedApp != null) {
      final activeTriggers = ButtonTrigger.values.where((candidate) {
        final candidatePair = supportedApp!.keymap.getKeyPair(button, trigger: candidate);
        return candidatePair != null && !candidatePair.hasNoAction;
      }).toList();

      if (activeTriggers.length > 1 && trigger != activeTriggers.first) {
        return Error(
          AppLocalizations.current.proSubscriptionRequiredForAdditionalTriggers,
          type: ErrorType.proRequired,
          button: keyPair.buttons.firstOrNull ?? button,
        );
      }
    }

    return NotHandled(
      '',
      button: keyPair.buttons.firstOrNull ?? button,
    );
  }
}

class StubActions extends BaseActions {
  StubActions({super.supportedModes = const []});

  final List<PerformedAction> performedActions = [];

  @override
  Future<ActionResult> performAction(
    ControllerButton button, {
    bool isKeyDown = true,
    bool isKeyUp = false,
    ButtonTrigger trigger = ButtonTrigger.singleClick,
  }) async {
    performedActions.add(PerformedAction(button, isDown: isKeyDown, isUp: isKeyUp, trigger: trigger));
    return Future.value(
      Error(
        AppLocalizations.current.pleaseSelectAConnectionMethodFirst,
        type: ErrorType.noConnectionMethod,
        button: button,
      ),
    );
  }

  /// No target yet: keys from remotes, keyboards and gamepads still register
  /// (Devices asks the rider to press one), see [AndroidHidKeys].
  @override
  void init(SupportedApp? supportedApp) {
    super.init(supportedApp);
    if (HostPlatform.isAndroid) core.androidHidKeys.attach(supportedApp);
  }

  @override
  void cleanup() {
    performedActions.clear();
    if (HostPlatform.isAndroid) core.androidHidKeys.dispose();
  }
}

class PerformedAction {
  final ControllerButton button;
  final bool isDown;
  final bool isUp;
  final ButtonTrigger trigger;

  PerformedAction(
    this.button, {
    required this.isDown,
    required this.isUp,
    this.trigger = ButtonTrigger.singleClick,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PerformedAction &&
          runtimeType == other.runtimeType &&
          button.copyWith(sourceDeviceId: null) == other.button.copyWith(sourceDeviceId: null) &&
          isDown == other.isDown &&
          isUp == other.isUp &&
          trigger == other.trigger;

  @override
  int get hashCode => Object.hash(button, isDown, isUp, trigger);

  @override
  String toString() {
    return '{button: $button, isDown: $isDown, isUp: $isUp, trigger: $trigger}';
  }
}
