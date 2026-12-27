import 'dart:async';
import 'dart:typed_data';

import 'package:dartx/dartx.dart';
import 'package:prop/prop.dart';
import 'package:universal_ble/universal_ble.dart';

/// Whether [error] is Android's refusal of a GATT call because another
/// operation on the link is still in flight.
bool isGattBusy(Object error) => error is UniversalBleException && error.code == UniversalBleErrorCode.writeRequestBusy;

/// A non-timeout GATT failure from [SramBleTransport], annotated with the
/// operation and characteristic that failed so a diagnostics line says what
/// broke (`… (read d905ee53-…)`). The original error stays in [cause].
class SramTransportException implements Exception {
  SramTransportException(this.operation, this.characteristic, this.cause);

  final String operation;
  final String characteristic;
  final Object cause;

  @override
  String toString() => '$cause ($operation $characteristic)';
}

/// `universal_ble`-backed [SramTransport]. Notifications flow through the app's
/// existing pipeline; the owning device calls [onNotification] from its
/// `processCharacteristic` callback.
///
/// Every GATT call rethrows its failure with the operation and characteristic
/// attached. A [TimeoutException] (universal_ble gives up on a command after
/// 10 s) stays a [TimeoutException] — `SramAxs` keys its wedged-link recovery
/// off the type — with the context appended to its message; anything else is
/// wrapped in a [SramTransportException].
///
/// Android refuses a GATT call with `WRITE_REQUEST_BUSY` while another
/// operation on the link is still in flight. That is usually momentary, so the
/// call is retried a few times; a busy that never clears (an earlier operation
/// whose callback never came) is rethrown, and `SramAxs` then treats the link
/// as wedged and reconnects.
class SramBleTransport implements SramTransport {
  SramBleTransport(this.deviceId, this.services, {this.busyRetryDelay = const Duration(milliseconds: 300)});

  /// Total attempts for a GATT call the platform keeps refusing as busy.
  static const busyAttempts = 4;

  final String deviceId;
  final List<BleService> services;
  final Duration busyRetryDelay;

  final Map<String, StreamController<Uint8List>> _controllers = {};

  StreamController<Uint8List> _ctrl(String characteristic) => _controllers.putIfAbsent(
        characteristic.toLowerCase(),
        () => StreamController<Uint8List>.broadcast(),
      );

  void onNotification(String characteristic, Uint8List value) =>
      _ctrl(characteristic).add(value);

  String? _serviceFor(String characteristic) => services
      .firstOrNullWhere((s) => s.characteristics.any((c) => c.uuid == characteristic.toLowerCase()))
      ?.uuid;

  Future<T> _withContext<T>(String operation, String characteristic, Future<T> Function() call) async {
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          return await call();
        } on UniversalBleException catch (e) {
          if (!isGattBusy(e) || attempt >= busyAttempts) rethrow;
          await Future<void>.delayed(busyRetryDelay);
        }
      }
    } on TimeoutException catch (e, st) {
      final message = '${e.message ?? 'timed out'} ($operation $characteristic)';
      Error.throwWithStackTrace(TimeoutException(message, e.duration), st);
    } catch (e, st) {
      Error.throwWithStackTrace(SramTransportException(operation, characteristic, e), st);
    }
  }

  @override
  Future<void> subscribe(String characteristic) async {
    final char = characteristic.toLowerCase();
    final service = _serviceFor(char);
    if (service == null) return;
    await _withContext('subscribe', char, () => UniversalBle.subscribeNotifications(deviceId, service, char));
  }

  @override
  Future<void> write(String characteristic, Uint8List data, {bool withoutResponse = false}) async {
    final char = characteristic.toLowerCase();
    final service = _serviceFor(char);
    if (service == null) throw StateError('SRAM: no service for $characteristic');
    await _withContext(
      'write',
      char,
      () => UniversalBle.write(deviceId, service, char, data, withoutResponse: withoutResponse),
    );
  }

  /// Reads of the control-trigger characteristic that came back as the bare
  /// 0xFF edge instead of the button event. On iOS/macOS such a read collides
  /// with the press notification, and its response is ALSO delivered through
  /// the notify callback, where it looks like one more press. `SramAxs` uses
  /// the count to tell that echo apart from a second lever pressed at once.
  int triggerCollisions = 0;

  @override
  Future<Uint8List> read(String characteristic) async {
    final char = characteristic.toLowerCase();
    final service = _serviceFor(char);
    if (service == null) throw StateError('SRAM: no service for $characteristic');
    final value = await _withContext('read', char, () => UniversalBle.read(deviceId, service, char));
    if (char == SramAxs.controlTriggerChar.toLowerCase() && value.length <= 1) triggerCollisions++;
    return value;
  }

  @override
  Stream<Uint8List> notifications(String characteristic) => _ctrl(characteristic).stream;

  @override
  List<String> readWriteCharacteristics() => [
        for (final service in services)
          for (final c in service.characteristics)
            if (c.properties.contains(CharacteristicProperty.read) &&
                c.properties.contains(CharacteristicProperty.write))
              c.uuid,
      ];
}
