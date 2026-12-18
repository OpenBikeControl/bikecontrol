import 'dart:async';

import 'package:bike_control/bluetooth/devices/elite/elite_sterzo.dart';
import 'package:bike_control/bluetooth/devices/gyroscope/gyroscope_steering.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter/services.dart';
import 'package:keypress_simulator/keypress_simulator.dart';

/// Switches between the trainer app and the app used before it, say a browser
/// with a video, and works that other app with arrow keys and Enter.
///
/// Keys normally go to the trainer app even from behind another window. Once
/// the rider has switched away with a button, the navigation buttons go to the
/// app in front instead, until the trainer app is back there. Shifting and
/// everything else keeps going to the ride.
class AppSwitcher {
  final KeyPressSimulator keys;

  AppSwitcher({KeyPressSimulator? keys}) : keys = keys ?? keyPressSimulator;

  bool _away = false;

  /// Whether the rider has switched to another app.
  bool get away => _away;

  /// Switches to the other side and answers with the name of the app in front.
  Future<String> toggle(List<String> trainerApp) async {
    final front = await keys.switchApp(trainerApp);
    _away = !front.isTarget;
    return front.name;
  }

  /// Presses the key [button] stands for in the app in front. Null when this
  /// press isn't for it.
  Future<PhysicalKeyboardKey?> press(
    ControllerButton button,
    KeyPair? keyPair, {
    required bool isKeyDown,
    required List<String> trainerApp,
  }) async {
    if (!_away) return null;
    final key = keyFor(button, keyPair);
    if (key == null) return null;
    final front = await keys.frontApp(trainerApp);
    // The rider may have gone back with the mouse.
    if (front == 'target') _away = false;
    if (front != 'other') return null;
    if (!isKeyDown) return key;
    final modifiers = _ownKey(keyPair) ? keyPair!.modifiers : const <ModifierKey>[];
    await keys.simulateKeyInFront(key, modifiers: modifiers, keyDown: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await keys.simulateKeyInFront(key, modifiers: modifiers, keyDown: false);
    return key;
  }

  /// Keys that move through another app. Any other key the rider picked, say
  /// one for shifting, is meant for the ride.
  static final _navigation = {
    PhysicalKeyboardKey.arrowUp,
    PhysicalKeyboardKey.arrowDown,
    PhysicalKeyboardKey.arrowLeft,
    PhysicalKeyboardKey.arrowRight,
    PhysicalKeyboardKey.enter,
    PhysicalKeyboardKey.escape,
    PhysicalKeyboardKey.space,
    PhysicalKeyboardKey.tab,
  };

  /// A navigation key the rider picked, rather than one that comes with a ride
  /// action.
  static bool _ownKey(KeyPair? keyPair) =>
      keyPair != null &&
      keyPair.inGameAction == null &&
      !keyPair.isSpecialKey &&
      _navigation.contains(keyPair.physicalKey);

  static PhysicalKeyboardKey? keyFor(ControllerButton button, KeyPair? keyPair) {
    if (_ownKey(keyPair)) return keyPair!.physicalKey;
    final mapped = keyPair != null && !keyPair.hasNoAction;
    // Leaning into a corner mustn't skip through a video.
    if (GyroscopeSteeringButtons.values.contains(button) || SterzoButtons.values.contains(button)) return null;
    return switch (mapped ? keyPair.inGameAction : button.action) {
      InGameAction.up || InGameAction.openActionBar => PhysicalKeyboardKey.arrowUp,
      InGameAction.down || InGameAction.uturn => PhysicalKeyboardKey.arrowDown,
      InGameAction.navigateLeft || InGameAction.steerLeft => PhysicalKeyboardKey.arrowLeft,
      InGameAction.navigateRight || InGameAction.steerRight => PhysicalKeyboardKey.arrowRight,
      InGameAction.select => PhysicalKeyboardKey.enter,
      InGameAction.back => PhysicalKeyboardKey.escape,
      _ => null,
    };
  }
}
