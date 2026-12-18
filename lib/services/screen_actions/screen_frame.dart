import 'dart:typed_data';
import 'dart:ui';

/// Width every capture is scaled to before anything is looked up in it. The
/// trainer app sizes its interface by the window's width, so at a fixed width
/// a button is the same size on every screen.
const int screenFrameWidth = 960;

/// One look at the trainer app's window: RGBA pixels, [screenFrameWidth] wide.
class ScreenFrame {
  final int width;
  final int height;
  final Uint8List rgba;

  /// Where the window sits on the screen, in the coordinates taps use.
  final Rect window;

  ScreenFrame({required this.width, required this.height, required this.rgba, required this.window})
    : assert(rgba.length >= width * height * 4);

  int r(int x, int y) => rgba[(y * width + x) * 4];
  int g(int x, int y) => rgba[(y * width + x) * 4 + 1];
  int b(int x, int y) => rgba[(y * width + x) * 4 + 2];

  bool contains(int x, int y) => x >= 0 && y >= 0 && x < width && y < height;

  /// The smallest of the three channels: high only where a pixel is white.
  int whiteness(int x, int y) {
    final i = (y * width + x) * 4;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final rg = r < g ? r : g;
    return rg < b ? rg : b;
  }

  /// [point] of this frame as a position on the screen.
  Offset toScreen(Offset point) => Offset(
    window.left + point.dx * window.width / width,
    window.top + point.dy * window.height / height,
  );

  Rect toScreenRect(Rect rect) => Rect.fromPoints(toScreen(rect.topLeft), toScreen(rect.bottomRight));
}
