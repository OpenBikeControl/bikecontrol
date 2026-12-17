import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:keypress_simulator_platform_interface/keypress_simulator_platform_interface.dart';

class KeyPressSimulator {
  KeyPressSimulator._();

  /// The shared instance of [KeyPressSimulator].
  static final KeyPressSimulator instance = KeyPressSimulator._();

  KeyPressSimulatorPlatform get _platform => KeyPressSimulatorPlatform.instance;

  Future<bool> isAccessAllowed() {
    return _platform.isAccessAllowed();
  }

  Future<void> requestAccess({bool onlyOpenPrefPane = false}) {
    return _platform.requestAccess(onlyOpenPrefPane: onlyOpenPrefPane);
  }

  Future<void> simulateMouseClickDown(Offset position) {
    return _platform.simulateMouseClick(position, keyDown: true);
  }

  Future<void> simulateMouseClickUp(Offset position) {
    return _platform.simulateMouseClick(position, keyDown: false);
  }

  /// Simulate key down.
  Future<void> simulateKeyDown(PhysicalKeyboardKey? key, [List<ModifierKey> modifiers = const [], String? targetApp]) {
    return _platform.simulateKeyPress(key: key, modifiers: modifiers, keyDown: true, targetApp: targetApp);
  }

  /// Simulate key up.
  Future<void> simulateKeyUp(PhysicalKeyboardKey? key, [List<ModifierKey> modifiers = const [], String? targetApp]) {
    return _platform.simulateKeyPress(key: key, modifiers: modifiers, keyDown: false, targetApp: targetApp);
  }

  /// Simulates a key for whichever app is in front.
  Future<void> simulateKeyInFront(
    PhysicalKeyboardKey key, {
    List<ModifierKey> modifiers = const [],
    required bool keyDown,
  }) {
    return _platform.simulateKeyPressInFront(key: key, modifiers: modifiers, keyDown: keyDown);
  }

  /// See [KeyPressSimulatorPlatform.switchApp].
  Future<({String name, bool isTarget})> switchApp(List<String> apps) => _platform.switchApp(apps);

  /// See [KeyPressSimulatorPlatform.frontApp].
  Future<String> frontApp(List<String> apps) => _platform.frontApp(apps);

  /// Simulate media key press.
  Future<void> simulateMediaKey(PhysicalKeyboardKey mediaKey) {
    return _platform.simulateMediaKey(mediaKey);
  }

  @Deprecated('Please use simulateKeyDown & simulateKeyUp methods.')
  Future<void> simulateCtrlCKeyPress() async {
    const key = PhysicalKeyboardKey.keyC;
    final modifiers = Platform.isMacOS ? [ModifierKey.metaModifier] : [ModifierKey.controlModifier];
    await simulateKeyDown(key, modifiers);
    await simulateKeyUp(key, modifiers);
  }

  @Deprecated('Please use simulateKeyDown & simulateKeyUp methods.')
  Future<void> simulateCtrlVKeyPress() async {
    const key = PhysicalKeyboardKey.keyV;
    final modifiers = Platform.isMacOS ? [ModifierKey.metaModifier] : [ModifierKey.controlModifier];
    await simulateKeyDown(key, modifiers);
    await simulateKeyUp(key, modifiers);
  }
}

final keyPressSimulator = KeyPressSimulator.instance;
