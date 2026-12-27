import 'dart:ffi';
import 'dart:io';

import 'package:bike_control/main.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:win32/win32.dart';

const _localeIMeasure = 0x0000000D;
const _localeReturnNumber = 0x20000000;

bool _failed = false;

/// Tests run on the developer's machine, whose own setting must not decide
/// them. They go through the locale unless they set this.
@visibleForTesting
bool? Function()? debugSystemUsesMetric;

/// Whether the rider's measurement system setting is metric, or null where the
/// platform can't tell (Android, Linux, web).
///
/// Flutter's own locale can't answer this on Apple platforms and Windows: it is
/// the preferred language, so "English (US)" reads as the US whatever region
/// and measurement system are set.
bool? systemUsesMetric() {
  if (debugSystemUsesMetric case final override?) return override();
  if (kIsWeb || _failed || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  try {
    return readSystemUsesMetric();
  } catch (e, s) {
    // Asked on every build, so one report is enough.
    _failed = true;
    recordError(e, s, context: 'systemUsesMetric');
    return null;
  }
}

@visibleForTesting
bool? readSystemUsesMetric() {
  if (Platform.isIOS || Platform.isMacOS) return _appleUsesMetric();
  if (Platform.isWindows) return _windowsUsesMetric();
  return null;
}

typedef _CopyCurrent = Pointer<Void> Function();
typedef _GetValue = Pointer<Void> Function(Pointer<Void> locale, Pointer<Void> key);

final _process = DynamicLibrary.process();
final _copyCurrent = _process.lookupFunction<_CopyCurrent, _CopyCurrent>('CFLocaleCopyCurrent');
final _getValue = _process.lookupFunction<_GetValue, _GetValue>('CFLocaleGetValue');
final _booleanValue = _process.lookupFunction<Uint8 Function(Pointer<Void>), int Function(Pointer<Void>)>(
  'CFBooleanGetValue',
);
final _release = _process.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('CFRelease');
final _usesMetricKey = _process.lookup<Pointer<Void>>('kCFLocaleUsesMetricSystem').value;

bool? _appleUsesMetric() {
  final locale = _copyCurrent();
  if (locale == nullptr) return null;
  try {
    // Owned by the locale, so only the locale is released.
    final value = _getValue(locale, _usesMetricKey);
    return value == nullptr ? null : _booleanValue(value) != 0;
  } finally {
    _release(locale);
  }
}

bool? _windowsUsesMetric() {
  final value = calloc<Uint32>();
  try {
    // The number is written over the text buffer, whose size counts in UTF-16 units.
    final written = GetLocaleInfoEx(nullptr, _localeIMeasure | _localeReturnNumber, value.cast(), 2);
    return written == 0 ? null : value.value == 0;
  } finally {
    calloc.free(value);
  }
}
