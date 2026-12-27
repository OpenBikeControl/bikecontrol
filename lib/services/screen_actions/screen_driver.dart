import 'dart:ui';

import 'package:bike_control/services/screen_actions/screen_frame.dart';

enum ScreenProblem {
  /// BikeControl may not look at the screen.
  noPermission,

  /// The trainer app has no window to look at.
  appNotVisible,

  /// The system didn't deliver a picture.
  captureFailed,
}

class ScreenException implements Exception {
  final ScreenProblem problem;
  final String? details;
  const ScreenException(this.problem, [this.details]);

  @override
  String toString() => 'ScreenException(${problem.name}${details == null ? '' : ': $details'})';
}

/// Looks at and taps the trainer app's window on this device.
abstract class ScreenDriver {
  /// Whether this system can show BikeControl another app's window at all.
  Future<bool> isSupported();

  Future<bool> hasPermission();

  /// Asks for what [hasPermission] needs. The rider may have to finish it in
  /// the system settings, so check [hasPermission] again later.
  Future<void> requestPermission();

  /// One look at the trainer app's window. Throws a [ScreenException].
  Future<ScreenFrame> capture();

  /// Taps [point], as [ScreenFrame.toScreen] gives it.
  Future<void> tap(Offset point);

  /// Draws a frame around [rect] on top of the trainer app, or removes it.
  Future<void> highlight(Rect? rect);
}
