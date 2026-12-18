import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';
import 'package:flutter/services.dart';

/// [ScreenDriver] over the platform channel the desktop and Android sides
/// both answer.
class MethodChannelScreenDriver implements ScreenDriver {
  static const MethodChannel _channel = MethodChannel('bikecontrol/screen_reader');

  /// What the trainer app's name, or package on Android, contains.
  final String app;

  const MethodChannelScreenDriver({required this.app});

  @override
  Future<bool> isSupported() async => await _channel.invokeMethod<bool>('isSupported') ?? false;

  @override
  Future<bool> hasPermission() async => await _channel.invokeMethod<bool>('hasPermission') ?? false;

  @override
  Future<void> requestPermission() => _channel.invokeMethod<void>('requestPermission');

  @override
  Future<ScreenFrame> capture() async {
    final Map<Object?, Object?> answer;
    try {
      answer = (await _channel.invokeMapMethod<Object?, Object?>('capture', {
        'app': app,
        'width': screenFrameWidth,
      }))!;
    } on PlatformException catch (e) {
      throw _problem(e);
    }
    return ScreenFrame(
      width: answer['width']! as int,
      height: answer['height']! as int,
      rgba: answer['rgba']! as Uint8List,
      window: Rect.fromLTWH(
        (answer['x']! as num).toDouble(),
        (answer['y']! as num).toDouble(),
        (answer['windowWidth']! as num).toDouble(),
        (answer['windowHeight']! as num).toDouble(),
      ),
    );
  }

  @override
  Future<void> tap(Offset point) async {
    try {
      await _channel.invokeMethod<void>('tap', {'app': app, 'x': point.dx, 'y': point.dy});
    } on PlatformException catch (e) {
      throw _problem(e);
    }
  }

  @override
  Future<void> highlight(Rect? rect) async {
    try {
      await _channel.invokeMethod<void>('highlight', {
        if (rect != null) ...{'x': rect.left, 'y': rect.top, 'width': rect.width, 'height': rect.height},
      });
    } on PlatformException catch (e) {
      throw _problem(e);
    }
  }

  static ScreenException _problem(PlatformException e) => ScreenException(
    ScreenProblem.values.asNameMap()[e.code] ?? ScreenProblem.captureFailed,
    e.message,
  );
}
