import 'dart:async';

import 'package:bike_control/bluetooth/incline/manual_incline_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/utils/wahoo_climb.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons;
import 'package:universal_ble/universal_ble.dart';

import '../bluetooth_device.dart';

/// Wahoo KICKR Climb — a beta accessory driven by the active bridge's sim grade
/// (auto) or by manual incline actions (manual hold). Direct-to-Climb BLE sink.
///
/// The Climb is told to go to a grade and has to be told again every half
/// second until it reports that it is there; its motor stops by itself a few
/// seconds after the last command.
class WahooKickrClimb extends BluetoothDevice with Accessory, ManualInclineDevice {
  WahooKickrClimb(super.scanResult)
    : super(availableButtons: const [], icon: LucideIcons.mountain, isBeta: true);

  /// How often the grade command is repeated while the mast moves.
  static const Duration repeatInterval = Duration(milliseconds: 500);

  /// How long a move may take before it is given up.
  static const Duration moveTimeout = Duration(seconds: 30);

  /// Test seam: overridable to capture writes without real BLE.
  @visibleForTesting
  Future<void> Function(Uint8List bytes)? debugWriteSink;

  /// True when the Climb is driven on its own control characteristic, false
  /// for a device that only offers the tilt control point.
  @visibleForTesting
  bool direct = false;

  int? _target;
  Timer? _repeat;
  int _repeatsLeft = 0;

  /// Grade commands sent that the Climb has not answered yet.
  int _unanswered = 0;

  /// Answers still to come for a grade that has been replaced since.
  int _stale = 0;
  bool _refused = false;

  @override
  Future<void> handleServices(List<BleService> services) async {
    for (final s in services) {
      debugPrint('[Climb] service ${s.uuid} chars=${s.characteristics.map((c) => c.uuid).toList()}');
    }
    final directService = services.firstOrNullWhere((e) => e.uuid == wahooClimbDirectServiceUuid);
    if (directService?.characteristics.any((e) => e.uuid == wahooClimbDirectCharacteristicUuid) ?? false) {
      direct = true;
      _refused = false;
      try {
        // The Climb ignores every command until this subscription is in place.
        await UniversalBle.subscribeNotifications(
          device.deviceId,
          wahooClimbDirectServiceUuid,
          wahooClimbDirectCharacteristicUuid,
        );
      } catch (e, s) {
        recordError(e, s, context: 'WahooKickrClimb: subscribe failed');
      }
      return;
    }

    direct = false;
    final service = services.firstOrNullWhere((e) => e.uuid == wahooClimbServiceUuid);
    if (service == null) {
      debugPrint('[Climb] no incline control service found — incompatible device');
      return;
    }
    final ch = service.characteristics.firstOrNullWhere((e) => e.uuid == wahooClimbCharacteristicUuid);
    if (ch == null) {
      debugPrint('[Climb] characteristic $wahooClimbCharacteristicUuid not found — incompatible device');
      return;
    }
    try {
      await UniversalBle.subscribeNotifications(device.deviceId, service.uuid, ch.uuid);
      await _write(Uint8List.fromList([wahooClimbGetTiltModeOpcode]));
    } catch (e, s) {
      recordError(e, s, context: 'WahooKickrClimb: request-control failed');
    }
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (!direct) {
      debugPrint('[Climb] notify $characteristic: $bytes');
      return;
    }
    final reply = wahooClimbDirectGradeReply(bytes);
    if (reply == null) return;
    if (_unanswered > 0) _unanswered--;
    if (_stale > 0) {
      _stale--;
      return;
    }
    switch (reply) {
      case WahooClimbDirectGradeReply.moving:
        break;
      case WahooClimbDirectGradeReply.arrived:
        if (_repeat == null) return;
        inclineReported.value = _target;
        await _endMove();
      case WahooClimbDirectGradeReply.refused:
        if (_refused) return;
        // 0x05 "unsupported" is for good. Any other refusal can be momentary
        // (the motor still stopping): this move ends, the next grade tries again.
        if (bytes[2] == 0x05) _refused = true;
        _cancelRepeat();
        actionStreamInternal.add(
          LogNotification(
            'KICKR Climb refused the grade command '
            '(${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')})',
          ),
        );
    }
  }

  @override
  Future<bool> writeInclineToDevice(int grade001Pct) async {
    if (!direct) {
      try {
        await _write(wahooClimbInclineToBytes(grade001Pct));
        return true;
      } catch (e, s) {
        recordError(e, s, context: 'WahooKickrClimb: writeIncline failed');
        return false;
      }
    }
    if (_refused) return false;
    final target = grade001Pct.clamp(kWahooClimbMinGrade001, kWahooClimbMaxGrade001);
    if (target != _target) {
      _stale = _unanswered;
      _target = target;
      // Not there yet: show what it was told until it arrives.
      inclineReported.value = null;
    }
    _repeatsLeft = moveTimeout.inMilliseconds ~/ repeatInterval.inMilliseconds;
    if (!await _sendGrade()) return false;
    _repeat ??= Timer.periodic(repeatInterval, (_) => _onRepeat());
    return true;
  }

  Future<void> _onRepeat() async {
    if (--_repeatsLeft <= 0) {
      actionStreamInternal.add(LogNotification('KICKR Climb did not report reaching the grade, stopping'));
      await _endMove();
      return;
    }
    await _sendGrade();
  }

  Future<bool> _sendGrade() async {
    final target = _target;
    if (target == null) return false;
    try {
      _unanswered++;
      await _write(wahooClimbDirectGradeToBytes(target));
      return true;
    } catch (e, s) {
      _cancelRepeat();
      recordError(e, s, context: 'WahooKickrClimb: writeIncline failed');
      return false;
    }
  }

  Future<void> _endMove() async {
    _cancelRepeat();
    try {
      await _write(wahooClimbDirectStopBytes);
    } catch (e, s) {
      recordError(e, s, context: 'WahooKickrClimb: stop failed');
    }
  }

  void _cancelRepeat() {
    _repeat?.cancel();
    _repeat = null;
    _unanswered = 0;
    _stale = 0;
  }

  @override
  Future<void> disconnect() async {
    _cancelRepeat();
    await super.disconnect();
  }

  Future<void> _write(Uint8List bytes) async {
    if (debugWriteSink != null) {
      await debugWriteSink!(bytes);
      return;
    }
    await UniversalBle.write(
      device.deviceId,
      direct ? wahooClimbDirectServiceUuid : wahooClimbServiceUuid,
      direct ? wahooClimbDirectCharacteristicUuid : wahooClimbCharacteristicUuid,
      bytes,
      withoutResponse: true,
    );
  }
}
