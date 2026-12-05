import 'dart:io';

import 'package:bike_control/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The BikeControl Safari extension, which ships inside the macOS app
/// (macos/SafariExtension). Safari turns it on in its own settings; see
/// macos/Runner/SafariExtensionChannel.swift.
class SafariExtension {
  static const MethodChannel _channel = MethodChannel('bike_control/safari_extension');

  @visibleForTesting
  static bool? debugIsMacOS;

  static bool get isAvailable => debugIsMacOS ?? (!kIsWeb && Platform.isMacOS);

  /// Whether Safari has the extension turned on. Off when Safari can't tell.
  static Future<bool> isEnabled() async {
    if (!isAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('isEnabled') ?? false;
    } on MissingPluginException {
      return false;
    } catch (e, s) {
      recordError(e, s, context: 'Safari extension state');
      return false;
    }
  }

  /// Opens Safari's settings at the extension, where the rider turns it on.
  static Future<void> openSettings() async {
    if (!isAvailable) return;
    try {
      await _channel.invokeMethod<void>('openSettings');
    } catch (e, s) {
      recordError(e, s, context: 'Safari extension settings');
    }
  }
}
