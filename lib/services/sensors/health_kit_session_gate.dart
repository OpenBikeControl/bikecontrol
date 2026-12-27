import 'dart:async';

import 'package:bike_control/main.dart' show recordError;
import 'package:flutter/widgets.dart' show AppLifecycleState;

import 'health_kit_channel.dart';
import 'health_kit_sensor_source.dart';

/// Ends Apple Health's workout session while BikeControl is in the background
/// and nothing uses the heart rate, and starts it again on the way back.
///
/// iOS keeps a workout session, and the activity icon in the status bar, alive
/// after the app that started it was closed. Closing an app tells Dart nothing
/// it could still act on, but the app goes to the background first: that is
/// where the session has to end.
///
/// Only the native side pauses. The source stays registered and selected.
class HealthKitSessionGate {
  HealthKitSessionGate({required this.source, required this.isInUse, DateTime Function() now = DateTime.now})
    : _now = now;

  /// How long the session outlives the trainer in the background, so a short
  /// drop costs no heart rate: iOS may refuse a new session from there.
  static const grace = Duration(minutes: 1);

  /// The Apple Health source, or null while it is not connected.
  final HealthKitSensorSource? Function() source;

  /// Whether anything reads the heart rate: a ride, the bridge, Broadcast.
  final bool Function() isInUse;

  final DateTime Function() _now;

  bool _foreground = true;

  /// When it was last in use since the app went to the background.
  DateTime? _lastUsedInBackground;

  /// This gate stopped the session; only then does it start it again.
  bool _paused = false;
  bool _startedInBackground = false;

  void onLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        final current = source();
        if (_startedInBackground && current != null && current.mode.value != HealthKitMode.session) {
          // Degraded to passive because iOS refused the session: try again
          // now that the app is in front.
          _guard(current.stop());
          _paused = true;
        }
        _startedInBackground = false;
      case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        if (_foreground) _lastUsedInBackground = null;
        _foreground = false;
      case AppLifecycleState.inactive:
        return;
    }
    sync();
  }

  /// Also called on a timer: use starts and ends in the background too.
  void sync() {
    final current = source();
    if (current == null) {
      _paused = false;
      return;
    }
    if (_wanted()) {
      if (!_paused) return;
      _paused = false;
      _startedInBackground = !_foreground;
      _guard(current.start());
    } else if (current.isRunning) {
      _paused = true;
      _guard(current.stop());
    }
  }

  bool _wanted() {
    if (_foreground) return true;
    if (isInUse()) {
      _lastUsedInBackground = _now();
      return true;
    }
    final lastUsed = _lastUsedInBackground;
    return lastUsed != null && _now().difference(lastUsed) < grace;
  }

  void _guard(Future<void> future) => unawaited(
    future.catchError((Object e, StackTrace s) => recordError(e, s, context: 'HealthKitSessionGate')),
  );
}
