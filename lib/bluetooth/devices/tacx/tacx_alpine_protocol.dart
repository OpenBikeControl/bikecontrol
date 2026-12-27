import 'dart:typed_data';

/// Garmin Tacx Alpine (gradient simulator with a steering fork mount). It is a
/// BLE device of its own, next to the trainer it is linked to.
///
/// Steering and incline were checked on a real Alpine linked to a NEO 3M.
const String tacxAlpineStatusServiceUuid = 'fe031000-17d0-470a-8798-4ad3e1c1f35b';
const String tacxAlpineSetpointUuid = 'fe031007-17d0-470a-8798-4ad3e1c1f35b';
const String tacxAlpineSteeringUuid = 'fe031008-17d0-470a-8798-4ad3e1c1f35b';
const String tacxAlpineSettingsServiceUuid = 'fe03a000-17d0-470a-8798-4ad3e1c1f35b';
const String tacxAlpineControlPointUuid = 'fe03a00f-17d0-470a-8798-4ad3e1c1f35b';

const int tacxAlpineSetInclineOpcode = 0x1b;
const int tacxAlpineResponseOpcode = 0x20;
const int kTacxAlpineSuccess = 0x01;

/// Incline range of the Alpine in 0.01% units (-10% .. +25%).
const int kTacxAlpineMinGrade001 = -1000;
const int kTacxAlpineMaxGrade001 = 2500;

/// The Alpine advertises as "Alpine 12345". The number is required, as other
/// brands sell Bluetooth devices called Alpine too.
bool isTacxAlpineName(String name) => RegExp(r'^(tacx )?alpine \d+$', caseSensitive: false).hasMatch(name.trim());

/// Steering in percent of full lock (-100 = left, +100 = right) from a
/// `[flags, int16 LE tenths]` frame, or null when it is too short.
double? tacxAlpineSteeringPercent(Uint8List bytes) {
  if (bytes.length < 3) return null;
  return ByteData.sublistView(bytes).getInt16(1, Endian.little) / 10;
}

/// `[0x1b, mode, int16 LE 0.01%]`, always in manual mode (1): it holds with a
/// trainer linked to the Alpine. In automatic mode (0) that trainer puts its own
/// grade back within two seconds, and the Alpine refuses it while in manual.
Uint8List tacxAlpineInclineToBytes(int grade001Pct) {
  final data = ByteData(4)
    ..setUint8(0, tacxAlpineSetInclineOpcode)
    ..setUint8(1, 1)
    ..setInt16(2, grade001Pct.clamp(kTacxAlpineMinGrade001, kTacxAlpineMaxGrade001), Endian.little);
  return data.buffer.asUint8List();
}

/// The result code of a `[0x20, opcode, result, ...]` reply to [opcode], or
/// null when [bytes] is not one.
int? tacxAlpineResult(Uint8List bytes, int opcode) {
  if (bytes.length < 3 || bytes[0] != tacxAlpineResponseOpcode || bytes[1] != opcode) return null;
  return bytes[2];
}

/// Where the Alpine is right now (0.01%), from a `[flags, mode, int16 LE 0.1%]`
/// setpoint frame. It follows the movement live.
int? tacxAlpineReportedIncline001(Uint8List bytes) {
  if (bytes.length < 4) return null;
  return ByteData.sublistView(bytes).getInt16(2, Endian.little) * 10;
}

/// Readable name of a result code, for logs.
String tacxAlpineResultName(int code) => switch (code) {
  1 => 'success',
  2 => 'unsupported',
  3 => 'invalid value',
  4 => 'failed',
  _ => 'unknown ($code)',
};
