import 'dart:async';

import 'package:bike_control/bluetooth/devices/smart_bike/smart_bike_trainer.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/prop.dart' show Logger;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../bluetooth_device.dart';

/// A Stages smart bike (SB20): one peripheral that is both a smart trainer
/// and the host of its own shift buttons. Classified by name as this
/// controller, so its buttons drive BikeControl; its trainer services are
/// listed a second time as a [SmartBikeTrainer] over the same link.
class StagesSmartBike extends BluetoothDevice with SmartBikeHost {
  StagesSmartBike(super.scanResult) : super(availableButtons: StagesSmartBikeButtons.values, isBeta: true);

  /// The buttons the bike reports as held right now.
  Set<ControllerButton> _held = const {};

  /// Test seam for writes to the bike's API characteristic.
  @visibleForTesting
  Future<void> Function(Uint8List bytes)? debugApiWriteSink;

  BleCharacteristic? _apiWrite;
  String? _apiServiceUuid;
  Timer? _gearResync;
  Timer? _gearAfterPress;
  StagesGear? _gear;
  StagesGear? _gearNumber;
  StagesGear? _frontRearGear;
  int _gearFrames = 0;

  /// The bike's own gear, once it said.
  @visibleForTesting
  StagesGear? get gear => _gear;

  /// The gear is asked again this often, in case the bike only answers.
  static const gearResyncInterval = Duration(seconds: 10);

  /// After a shift button, the gear is asked once this much later.
  static const gearAfterPressDelay = Duration(milliseconds: 300);

  void _log(String message) => actionStreamInternal.add(LogNotification('$this [Stages beta]: $message'));

  @override
  Set<String> get controllerServiceUuids => {
    StagesSmartBikeConstants.BUTTON_SERVICE_UUID,
    StagesSmartBikeConstants.API_SERVICE_UUID,
  };

  @override
  Set<String> get controllerCharacteristicUuids => {
    StagesSmartBikeConstants.BUTTON_CHARACTERISTIC_UUID,
    StagesSmartBikeConstants.API_NOTIFY_UUID,
  };

  @override
  Future<void> handleServices(List<BleService> services) async {
    final service = services.firstOrNullWhere(
      (e) => e.uuid.toLowerCase() == StagesSmartBikeConstants.BUTTON_SERVICE_UUID,
    );
    final characteristic = service?.characteristics.firstOrNullWhere(
      (e) => e.uuid.toLowerCase() == StagesSmartBikeConstants.BUTTON_CHARACTERISTIC_UUID,
    );

    if (characteristic != null) {
      await UniversalBle.subscribeNotifications(device.deviceId, service!.uuid, characteristic.uuid);
    }

    await attachTrainer(services);
    await _startGearReading(services);

    if (characteristic == null) {
      final missing = service == null
          ? 'Service not found: ${StagesSmartBikeConstants.BUTTON_SERVICE_UUID}'
          : 'Characteristic not found: ${StagesSmartBikeConstants.BUTTON_CHARACTERISTIC_UUID}';
      // Nothing to offer without the buttons unless the bike is a trainer.
      if (trainer == null) throw Exception(missing);
      core.connection.signalNotification(LogNotification('$this: $missing — trainer only'));
    }
  }

  /// Reads the bike's own gear on its API service: subscribe, then ask for
  /// both gear readouts. The bike is expected to push a gear frame on every
  /// shift; it is asked again after a shift button and every
  /// [gearResyncInterval] in case it only answers.
  Future<void> _startGearReading(List<BleService> services) async {
    final service = services.firstOrNullWhere((s) => s.uuid.toLowerCase() == StagesSmartBikeConstants.API_SERVICE_UUID);
    final notify = service?.characteristics.firstOrNullWhere(
      (c) => c.uuid.toLowerCase() == StagesSmartBikeConstants.API_NOTIFY_UUID,
    );
    final write = service?.characteristics.firstOrNullWhere(
      (c) => c.uuid.toLowerCase() == StagesSmartBikeConstants.API_WRITE_UUID,
    );
    if (service == null || notify == null || write == null) {
      _log('no gear readout (API service ${service == null ? 'missing' : 'incomplete'})');
      return;
    }
    _apiServiceUuid = service.uuid;
    _apiWrite = write;
    try {
      await UniversalBle.subscribeNotifications(device.deviceId, service.uuid, notify.uuid);
    } catch (e, s) {
      _log('subscribe gear readout failed: $e');
      await recordError(e, s, context: 'StagesSmartBike: subscribe beb0');
      return;
    }
    await _requestGear(all: true);
    _gearResync?.cancel();
    _gearResync = Timer.periodic(gearResyncInterval, (_) => unawaited(_requestGear()));
  }

  Future<void> _requestGear({bool all = false}) async {
    if (all) await _writeApi(StagesSmartBikeConstants.REQUEST_GEARS);
    await _writeApi(StagesSmartBikeConstants.REQUEST_GEAR);
  }

  Future<void> _writeApi(List<int> bytes) async {
    final data = Uint8List.fromList(bytes);
    Logger.trace(() => '$this stages> beb1 ${_hex(bytes)}');
    try {
      if (debugApiWriteSink case final sink?) {
        await sink(data);
        return;
      }
      final characteristic = _apiWrite;
      final serviceUuid = _apiServiceUuid;
      if (characteristic == null || serviceUuid == null) return;
      final props = characteristic.properties;
      await UniversalBle.write(
        device.deviceId,
        serviceUuid,
        characteristic.uuid,
        data,
        withoutResponse:
            props.contains(CharacteristicProperty.writeWithoutResponse) &&
            !props.contains(CharacteristicProperty.write),
      );
    } catch (e, s) {
      _log('gear request ${_hex(bytes)} failed: $e');
      await recordError(e, s, context: 'StagesSmartBike: write beb1');
    }
  }

  void _handleApiFrame(Uint8List bytes) {
    final hex = _hex(bytes);
    Logger.trace(() => '$this stages< beb0 $hex');
    final gear = StagesGear.parse(bytes);
    _gearFrames++;
    if (gear == null) {
      if (_gearFrames <= 20) _log('beb0 frame not a gear readout: $hex');
      return;
    }
    // The bike has two readouts of the same gear (`2-7` and `11` of 25). The
    // single number is the one asked again after every shift, so it is the
    // one shown; the two-number readout only stands in until it arrives.
    if (gear.front == null) {
      _gearNumber = gear;
    } else {
      _frontRearGear = gear;
    }
    final shown = _gearNumber ?? _frontRearGear!;
    if (shown == _gear) return;
    _log('bike gear ${_gear ?? '-'} → $shown ($hex)');
    _gear = shown;
    // The bike's gear is the trainer's own gear: shown, and ridden as it is
    // when the rider picked "Use the trainer's gears".
    trainer?.reportTrainerOwnGear(shown.toTrainerOwnGear());
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (!isControllerCharacteristic(characteristic)) {
      return forwardToTrainer(characteristic, bytes);
    }
    if (characteristic.toLowerCase() == StagesSmartBikeConstants.API_NOTIFY_UUID) {
      _handleApiFrame(bytes);
      return;
    }
    final frame = StagesButtonFrame.parse(bytes);
    if (frame == null) return;
    if (_apiWrite != null &&
        frame.buttons.any((b) => b.action == InGameAction.shiftUp || b.action == InGameAction.shiftDown)) {
      // If the bike only answers, this keeps its gear current after a shift.
      _gearAfterPress?.cancel();
      _gearAfterPress = Timer(gearAfterPressDelay, () => unawaited(_requestGear()));
    }

    final held = frame.isRelease ? const <ControllerButton>{} : frame.buttons.toSet();
    // The bike streams the held frame for as long as a button is down; only a
    // change of what is held is a press or a release. Long press and repeat
    // are timed by the shared button handling, not by this stream.
    if (held.length == _held.length && held.containsAll(_held)) return;
    _held = held;
    await handleButtonsClicked(held.isEmpty ? [] : frame.buttons);
  }

  @override
  Future<void> disconnect() {
    _held = const {};
    _gearResync?.cancel();
    _gearResync = null;
    _gearAfterPress?.cancel();
    _gearAfterPress = null;
    _apiWrite = null;
    _apiServiceUuid = null;
    _gear = null;
    _gearNumber = null;
    _frontRearGear = null;
    _gearFrames = 0;
    trainer?.reportTrainerOwnGear(null);
    return super.disconnect();
  }

  static String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
}

/// The bike's own gear, from an 11-byte `0C` frame on its API notify
/// characteristic. Sub-type 02 (byte 2) carries one gear number at byte 4;
/// sub-type 01 carries two u16 LE values at bytes 5–6 and 7–8, read as front
/// and rear. Gears count from 1: a frame of another sub-type, or one whose
/// gear is 0, is not a gear readout.
class StagesGear {
  const StagesGear({required this.gear, this.front});

  final int gear;

  /// Set on the two-number readout.
  final int? front;

  static StagesGear? parse(List<int> bytes) {
    if (bytes.length != 11 || bytes[0] != 0x0C) return null;
    switch (bytes[2]) {
      case 0x02:
        final gear = bytes[4];
        return gear == 0 ? null : StagesGear(gear: gear);
      case 0x01:
        final front = bytes[5] | (bytes[6] << 8);
        final rear = bytes[7] | (bytes[8] << 8);
        return front == 0 || rear == 0 ? null : StagesGear(front: front, gear: rear);
      default:
        return null;
    }
  }

  /// The SB20 has 25 gears; the two-number readout's counts are not known.
  /// A trainer app's readout gets a range that holds the gear either way.
  TrainerOwnGear toTrainerOwnGear() {
    final front = this.front;
    if (front == null) {
      return TrainerOwnGear(gear: gear, min: 1, max: gear > 25 ? gear : 25, label: '$gear');
    }
    return TrainerOwnGear(
      gear: gear,
      min: 1,
      max: gear > 11 ? gear : 11,
      label: '$front-$gear',
      front: front,
      frontCount: front > 2 ? front : 2,
    );
  }

  @override
  bool operator ==(Object other) => other is StagesGear && other.gear == gear && other.front == front;

  @override
  int get hashCode => Object.hash(gear, front);

  @override
  String toString() => front == null ? '$gear' : '$front-$gear';
}

/// One frame from the button characteristic: `<type> 00 <bitmask u16 LE>`,
/// the bitmask one bit per button. Type 0x01 is streamed while held, 0x03 is
/// sent once mid-press (and carries the bitmask twice), 0x04 / 0x08 end the
/// press.
class StagesButtonFrame {
  const StagesButtonFrame._({required this.isRelease, required this.buttons});

  final bool isRelease;

  /// The buttons a held frame names, in bit order; empty for a release.
  final List<ControllerButton> buttons;

  static const _held = 0x01;
  static const _releases = {0x04, 0x08};

  /// The frame [bytes] carry, or null when they carry nothing to act on: the
  /// mid-press commit, an unknown type, or too short to read.
  static StagesButtonFrame? parse(Uint8List bytes) {
    if (bytes.length < 4) return null;
    final type = bytes[0];
    if (_releases.contains(type)) return const StagesButtonFrame._(isRelease: true, buttons: []);
    if (type != _held) return null;
    final mask = bytes[2] | (bytes[3] << 8);
    return StagesButtonFrame._(
      isRelease: false,
      buttons: [
        for (final entry in StagesSmartBikeConstants.bitToButton.entries)
          if (mask & entry.key != 0) entry.value,
      ],
    );
  }
}

class StagesSmartBikeConstants {
  static const String BUTTON_SERVICE_UUID = '0c46be5f-9c22-48ff-ae0e-c6eae1a2f4e5';
  static const String BUTTON_CHARACTERISTIC_UUID = '0c46be60-9c22-48ff-ae0e-c6eae1a2f4e5';

  /// The bike's own API (telemetry, settings, its gear). BikeControl only
  /// reads the gear there; the trainer role does not mirror it.
  static const String API_SERVICE_UUID = '0c46beaf-9c22-48ff-ae0e-c6eae1a2f4e5';
  static const String API_NOTIFY_UUID = '0c46beb0-9c22-48ff-ae0e-c6eae1a2f4e5';
  static const String API_WRITE_UUID = '0c46beb1-9c22-48ff-ae0e-c6eae1a2f4e5';

  /// Asks for the two-number gear readout.
  static const List<int> REQUEST_GEARS = [0x0C, 0x00, 0x01];

  /// Asks for the single gear number.
  static const List<int> REQUEST_GEAR = [0x0C, 0x00, 0x02];

  /// The advertised name is `Stages Bike <4 digits>`.
  static bool matchesName(String name) => name.toUpperCase().startsWith('STAGES BIKE');

  static const Map<int, ControllerButton> bitToButton = {
    0x0001: StagesSmartBikeButtons.leftUp,
    0x0002: StagesSmartBikeButtons.leftDown,
    0x0004: StagesSmartBikeButtons.leftThird,
    0x0008: StagesSmartBikeButtons.rightUp,
    0x0010: StagesSmartBikeButtons.rightDown,
    0x0020: StagesSmartBikeButtons.rightThird,
  };
}

class StagesSmartBikeButtons {
  static const ControllerButton leftUp = ControllerButton(
    'stagesLeftUp',
    action: InGameAction.shiftUp,
    icon: LucideIcons.plus,
    color: Colors.black,
  );
  static const ControllerButton leftDown = ControllerButton(
    'stagesLeftDown',
    action: InGameAction.shiftDown,
    icon: LucideIcons.minus,
    color: Colors.black,
  );
  static const ControllerButton leftThird = ControllerButton(
    'stagesLeftThird',
    action: InGameAction.navigateLeft,
    icon: LucideIcons.chevronLeft,
    color: Colors.black,
  );
  static const ControllerButton rightUp = ControllerButton(
    'stagesRightUp',
    action: InGameAction.shiftUp,
    icon: LucideIcons.plus,
    color: Colors.black,
  );
  static const ControllerButton rightDown = ControllerButton(
    'stagesRightDown',
    action: InGameAction.shiftDown,
    icon: LucideIcons.minus,
    color: Colors.black,
  );
  static const ControllerButton rightThird = ControllerButton(
    'stagesRightThird',
    action: InGameAction.navigateRight,
    icon: LucideIcons.chevronRight,
    color: Colors.black,
  );

  static const List<ControllerButton> values = [
    leftUp,
    leftDown,
    leftThird,
    rightUp,
    rightDown,
    rightThird,
  ];
}
