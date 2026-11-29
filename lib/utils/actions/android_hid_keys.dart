import 'dart:async';

import 'package:accessibility/accessibility.dart';
import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, ValueNotifier, visibleForTesting;

/// Keys from Bluetooth keyboards, media remotes and gamepads that Android's
/// accessibility service catches and hands to BikeControl.
///
/// One per app, independent of the action handler: the keys come in whether
/// the trainer app runs on this device (AndroidActions) or on another one
/// (RemoteActions), and the handler is replaced on every target change.
class AndroidHidKeys {
  final accessibility = Accessibility();

  StreamSubscription<AKeyEvent>? _keysSubscription;
  StreamSubscription<void>? _keymapSubscription;
  AppLifecycleListener? _lifecycleListener;
  SupportedApp? _supportedApp;

  /// Whether BikeControl's accessibility service is switched on, null until
  /// first checked. Rechecked whenever the app comes back to the front, since
  /// it is switched on in the system settings.
  final accessibilityEnabled = ValueNotifier<bool?>(null);

  /// Keys from HID devices and gamepads only reach BikeControl behind the
  /// trainer app through the accessibility service, for any target. False
  /// while it is unknown, so nobody is asked for it on a guess.
  bool get needsAccessibility => HostPlatform.isAndroid && accessibilityEnabled.value == false;

  Future<void> refreshAccessibilityEnabled() async {
    final bool enabled;
    try {
      enabled = await accessibility.hasPermission();
    } on PlatformException {
      return; // Unknown: no gamepad warning rather than a wrong one.
    }
    if (enabled == accessibilityEnabled.value) return;
    accessibilityEnabled.value = enabled;
    // Gamepads need it to work behind the trainer app (see GamepadDevice.setupNeed).
    core.connection.gamepadDevices.forEach(core.connection.signalChange);
  }

  /// Listens for keys (once) and tells the service which keys [supportedApp]
  /// maps, so it takes those even while BikeControl is in the background.
  void attach(SupportedApp? supportedApp) {
    unawaited(refreshAccessibilityEnabled());
    _lifecycleListener ??= AppLifecycleListener(onResume: () => unawaited(refreshAccessibilityEnabled()));
    _keysSubscription ??= hidKeyPressed().listen(
      handleHidKey,
      onError: (Object e, StackTrace s) => recordError(e, s, context: 'AndroidHidKeys.hidKeyPressed'),
    );

    _supportedApp = supportedApp;
    updateHandledKeys();
    _keymapSubscription?.cancel();
    _keymapSubscription = supportedApp?.keymap.updateStream.listen((_) => updateHandledKeys());
  }

  void dispose() {
    _keysSubscription?.cancel();
    _keysSubscription = null;
    _keymapSubscription?.cancel();
    _keymapSubscription = null;
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
  }

  void ignoreHidDevices() {
    unawaited(
      accessibility.ignoreHidDevices().catchError(
        (Object e, StackTrace s) => recordError(e, s, context: 'AndroidHidKeys.ignoreHidDevices'),
      ),
    );
  }

  void updateHandledKeys() {
    final app = _supportedApp;
    final List<String> handledKeys;
    if (app == null) {
      handledKeys = [];
    } else {
      // Get all keys from the keymap that have a mapping defined
      handledKeys = app.keymap.keyPairs
          .filter((keyPair) => !keyPair.hasNoAction)
          .expand((keyPair) => keyPair.buttons)
          .filter((e) => e.action == null && e.icon == null)
          // Gamepad buttons are named after the normalized button ("a"); the
          // service sees the Android key ("KEYCODE_BUTTON_A").
          .expand((button) => [button.name, ?GamepadDevice.androidKeyCodes[button.name]])
          .toSet()
          .toList();
    }
    unawaited(
      accessibility
          .setHandledKeys(handledKeys)
          .catchError((Object e, StackTrace s) => recordError(e, s, context: 'AndroidHidKeys.setHandledKeys')),
    );
  }

  /// A key the accessibility service caught from a HID device (keyboard,
  /// remote, or a gamepad behind the trainer app).
  @visibleForTesting
  void handleHidKey(AKeyEvent keyPressed) {
    final gamepad = core.connection.gamepadDevices.firstOrNullWhere((d) => d.name == keyPressed.source);
    if (gamepad != null && (keyPressed.keyDown || keyPressed.keyUp)) {
      if (gamepad.handleAccessibilityKey(keyPressed.hidKey, keyDown: keyPressed.keyDown)) return;
      // Not a gamepad button: a HID keyboard or remote that Android also lists
      // as a gamepad. Its keys are handled like any other HID keyboard's.
    }
    final hidDevice = HidDevice(keyPressed.source);
    final button = hidDevice.getOrAddButton(keyPressed.hidKey, () => ControllerButton(keyPressed.hidKey));

    // Not the gamepad of the same name: its buttons are the normalized gamepad
    // ones, these keys get a HID device of their own.
    var availableDevice = core.connection.controllerDevices.firstOrNullWhere(
      (e) => e is! GamepadDevice && e.toString() == hidDevice.toString(),
    );
    if (availableDevice == null) {
      core.connection.addDevices([hidDevice]);
      availableDevice = hidDevice;
    } else {
      availableDevice.supportsLongPress = false;
    }
    if (keyPressed.keyDown) {
      availableDevice.handleButtonsClicked([button]);
    } else if (keyPressed.keyUp) {
      availableDevice.handleButtonsClicked([]);
    }
  }
}
