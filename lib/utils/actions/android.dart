import 'dart:async';

import 'package:accessibility/accessibility.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/android_hid_keys.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/keymap_explanation.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ValueNotifier;

import '../keymap/apps/supported_app.dart';
import '../single_line_exception.dart';

class AndroidActions extends BaseActions {
  WindowEvent? windowInfo;

  Accessibility get accessibilityHandler => core.androidHidKeys.accessibility;
  StreamSubscription<WindowEvent>? _accessibilitySubscription;

  /// Whether BikeControl's accessibility service is switched on, null until
  /// first checked (see [AndroidHidKeys.accessibilityEnabled]).
  ValueNotifier<bool?> get accessibilityEnabled => core.androidHidKeys.accessibilityEnabled;

  Future<void> refreshAccessibilityEnabled() => core.androidHidKeys.refreshAccessibilityEnabled();

  AndroidActions({super.supportedModes = const [SupportedMode.touch, SupportedMode.media]});

  @override
  void init(SupportedApp? supportedApp) {
    super.init(supportedApp);
    _accessibilitySubscription?.cancel();
    _accessibilitySubscription = streamEvents().listen((windowEvent) {
      if (supportedApp != null) {
        windowInfo = windowEvent;
      }
    });
    // HID keys are taken for any target, see AndroidHidKeys.
    core.androidHidKeys.attach(supportedApp);
  }

  @override
  Future<ActionResult> performMediaKey(PhysicalKeyboardKey key, {required ControllerButton button}) async {
    final action = switch (key) {
      PhysicalKeyboardKey.mediaTrackNext => MediaAction.next,
      PhysicalKeyboardKey.mediaPlayPause => MediaAction.playPause,
      PhysicalKeyboardKey.audioVolumeUp => MediaAction.volumeUp,
      PhysicalKeyboardKey.audioVolumeDown => MediaAction.volumeDown,
      _ => throw SingleLineException("No action for key: ${mediaKeyLabel(key)}"),
    };
    await accessibilityHandler.controlMedia(action);
    // Increment command count after successful execution
    await IAPManager.instance.incrementCommandCount();
    return Success("Key pressed: ${mediaKeyLabel(key)}", button: button);
  }

  @override
  Future<ActionResult> performAction(
    ControllerButton button, {
    required bool isKeyDown,
    required bool isKeyUp,
    ButtonTrigger trigger = ButtonTrigger.singleClick,
  }) async {
    final superResult = await super.performAction(button, isKeyDown: isKeyDown, isKeyUp: isKeyUp, trigger: trigger);
    if (superResult is! NotHandled) {
      // Increment command count after successful execution
      return superResult;
    }
    final app = supportedApp;
    if (app == null) {
      return Error(
        AppLocalizations.current.couldNotPerformButtonnamesplitbyuppercaseNoKeymapSet(button.name.splitByUpperCase()),
        type: ErrorType.noKeymapSet,
        button: button,
      );
    }
    final keyPair = app.keymap.getKeyPair(button, trigger: trigger);
    if (keyPair == null) {
      return Error(
        AppLocalizations.current.noActionAssignedForButton(button.name.splitByUpperCase()),
        type: ErrorType.noActionAssigned,
        button: button,
      );
    }

    // BaseActions consumes the release for these discrete shifts.
    if (keyPair.gearsPerPress > 1) isKeyUp = true;

    if (keyPair.isSpecialKey) {
      return performMediaKey(keyPair.physicalKey!, button: keyPair.buttons.firstOrNull ?? button);
    }

    if (keyPair.androidAction == AndroidSystemAction.assistant) {
      try {
        await _launchAssistant();
      } on PlatformException {
        return Error(
          'No assistant app available on this device',
          button: keyPair.buttons.firstOrNull,
        );
      }
    }

    if (keyPair.androidAction != null && keyPair.androidAction != AndroidSystemAction.assistant) {
      if (!core.settings.getLocalEnabled() || !core.logic.showLocalControl || !isKeyDown) {
        return Ignored(
          'Global action ignored',
          button: keyPair.buttons.firstOrNull,
        );
      }
      if (!core.settings.mayUseAccessibilityGestures()) return _gesturesNeedConsent(keyPair, button);
      await accessibilityHandler.performGlobalAction(keyPair.androidAction!.globalAction!);
      await IAPManager.instance.incrementCommandCount();
      return Success(
        "Global action: ${keyPair.androidAction!.title}",
        button: keyPair.buttons.firstOrNull,
      );
    }

    final intentAction = keyPair.fullAndroidIntentAction;
    if (intentAction != null) {
      if (!isKeyDown) {
        return Ignored(
          'Custom intent ignored',
          button: keyPair.buttons.firstOrNull,
        );
      }
      try {
        await AndroidIntent(action: intentAction).sendBroadcast();
      } on PlatformException catch (e) {
        return Error(
          'Could not broadcast intent "$intentAction": ${e.message}',
          button: keyPair.buttons.firstOrNull,
        );
      }
      await IAPManager.instance.incrementCommandCount();
      return Success(
        "Custom intent broadcast: $intentAction",
        button: keyPair.buttons.firstOrNull,
      );
    }

    final point = await resolveTouchPosition(keyPair: keyPair, windowInfo: windowInfo);
    if (point != Offset.zero) {
      if (!core.settings.mayUseAccessibilityGestures()) return _gesturesNeedConsent(keyPair, button);
      try {
        // A shift set to more than one gear per press: that many taps.
        await BaseActions.pressExtraGears(
          keyPair,
          isKeyDown: isKeyDown,
          click: () => accessibilityHandler.performTouch(point.dx, point.dy, isKeyDown: true, isKeyUp: true),
        );
        await accessibilityHandler.performTouch(point.dx, point.dy, isKeyDown: isKeyDown, isKeyUp: isKeyUp);
      } on PlatformException {
        return Error(
          "Accessibility Service not working. Follow instructions at https://dontkillmyapp.com/",
          button: keyPair.buttons.firstOrNull,
        );
      }
      // Increment command count after successful execution
      await IAPManager.instance.incrementCommandCount();
      return Success(
        "Touch performed at: ${point.dx.toInt()}, ${point.dy.toInt()} -> ${isKeyDown && isKeyUp
            ? "click"
            : isKeyDown
            ? "down"
            : "up"}",
        button: keyPair.buttons.firstOrNull,
      );
    }
    return Error(
      AppLocalizations.current.noActionAssignedForButton(button.name.splitByUpperCase()),
      type: ErrorType.noActionAssigned,
      button: keyPair.buttons.firstOrNull,
    );
  }

  /// Touch gestures and global actions need the full accessibility
  /// disclosure; a rider who only accepted the keys-only one has not agreed.
  Error _gesturesNeedConsent(KeyPair keyPair, ControllerButton button) => Error(
    AppLocalizations.current.accessibilityGesturesNeedConsent,
    type: ErrorType.noConnectionMethod,
    button: keyPair.buttons.firstOrNull ?? button,
  );

  Future<void> _launchAssistant() async {
    final intents = [
      AndroidIntent(action: 'android.intent.action.VOICE_COMMAND'),
      AndroidIntent(action: 'android.intent.action.VOICE_ASSIST'),
      AndroidIntent(action: 'android.intent.action.ASSIST'),
    ];
    PlatformException? lastException;

    for (final intent in intents) {
      try {
        await intent.launch();
        return;
      } on PlatformException catch (e) {
        lastException = e;
      }
    }

    throw PlatformException(
      code: 'assistant_unavailable',
      message: lastException?.message ?? AppLocalizations.current.couldNotLaunchAssistant,
    );
  }

  @override
  void cleanup() {
    _accessibilitySubscription?.cancel();
    _accessibilitySubscription = null;
    core.androidHidKeys.dispose();
  }
}
