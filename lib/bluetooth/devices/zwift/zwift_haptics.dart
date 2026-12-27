import 'dart:typed_data';

/// Which side of a controller vibrates.
enum ZwiftHapticSide {
  left(0),
  right(1),
  both(2);

  const ZwiftHapticSide(this.value);

  final int value;
}

/// The vibration commands Zwift controllers understand (opcode 0x12). A
/// command plays either a pattern stored in the controller or a short wave
/// sent along with it.
abstract final class ZwiftHaptics {
  /// Stored pattern: no gear left in that direction.
  static const limitPattern = 0x20;

  /// A gear change. From 0 (strongest) to 127 (off).
  static const rideShiftWave = [0, 30, 30, 0];
  static const playShiftWave = [0, 100, 100, 0];

  static Uint8List pattern(int id, {ZwiftHapticSide side = ZwiftHapticSide.both}) => _command(side, [0x18, id]);

  static Uint8List wave(List<int> values, {ZwiftHapticSide side = ZwiftHapticSide.both}) {
    assert(values.isNotEmpty && values.length <= 15, 'a wave holds 1 to 15 values');
    return _command(side, [0x22, values.length, ...values]);
  }

  static Uint8List _command(ZwiftHapticSide side, List<int> what) {
    final parameters = [0x08, side.value, 0x10, 0x00, ...what];
    return Uint8List.fromList([0x12, 0x12, parameters.length + 2, 0x0A, parameters.length, ...parameters]);
  }
}
