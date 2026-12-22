import 'dart:async';

import 'package:bike_control/bluetooth/devices/smart_bike/smart_bike_trainer.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/prop.dart' show Logger;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../bluetooth_device.dart';

/// A Wattbike Atom: one peripheral that is both a smart trainer and the host
/// of its shifters. Classified by name as this controller, so its shifter
/// buttons drive BikeControl; its trainer services are listed a second time as
/// a [SmartBikeTrainer] over the same link.
///
/// The shifters report two ways, depending on how the rider set them up in
/// the Wattbike app: as button presses, or as the bike's own gear after it
/// shifted itself. Presses are buttons here; the gear is the trainer's own
/// gear.
class WattbikeAtom extends BluetoothDevice with SmartBikeHost {
  WattbikeAtom(super.scanResult) : super(availableButtons: WattbikeAtomButtons.values, isBeta: true);

  int? _gear;
  int _otherFrames = 0;

  /// The bike's own gear, once it said.
  @visibleForTesting
  int? get gear => _gear;

  void _log(String message) => actionStreamInternal.add(LogNotification('$this [Wattbike beta]: $message'));

  @override
  Set<String> get controllerServiceUuids => {WattbikeAtomConstants.SERVICE_UUID};

  @override
  Set<String> get controllerCharacteristicUuids => {WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID};

  @override
  Future<void> handleServices(List<BleService> services) async {
    final service = services.firstOrNullWhere((e) => e.uuid.toLowerCase() == WattbikeAtomConstants.SERVICE_UUID);
    final characteristic = service?.characteristics.firstOrNullWhere(
      (e) => e.uuid.toLowerCase() == WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID,
    );

    if (characteristic != null) {
      await UniversalBle.subscribeNotifications(device.deviceId, service!.uuid, characteristic.uuid);
    }

    await attachTrainer(services);

    if (characteristic == null) {
      final missing = service == null
          ? 'Service not found: ${WattbikeAtomConstants.SERVICE_UUID}'
          : 'Characteristic not found: ${WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID}';
      // Nothing to offer without the shifters unless the bike is a trainer.
      if (trainer == null) throw Exception(missing);
      core.connection.signalNotification(LogNotification('$this: $missing — trainer only'));
    }
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (!isControllerCharacteristic(characteristic)) {
      return forwardToTrainer(characteristic, bytes);
    }
    final frame = WattbikeFrame.parse(bytes);
    switch (frame) {
      case WattbikeButtonFrame(:final button, :final press):
        Logger.trace(() => '$this wattbike< ${_hex(bytes)}');
        _log('${button.name} ${press.name}');
        await _press(button, press);
      case WattbikeGearFrame(gear: final gear):
        Logger.trace(() => '$this wattbike< ${_hex(bytes)}');
        if (gear == _gear) return;
        _log('bike gear ${_gear ?? '-'} → $gear');
        _gear = gear;
        // The bike shifted itself: shown, and ridden as it is when the rider
        // picked "Use the trainer's gears".
        trainer?.reportTrainerOwnGear(WattbikeAtomConstants.trainerOwnGear(gear));
      case null:
        // The bike streams its ride data on the same characteristic.
        _otherFrames++;
        if (_otherFrames <= 3) Logger.trace(() => '$this wattbike< ${_hex(bytes)}');
    }
  }

  /// The bike reports a finished gesture, never a held button, so each one is
  /// played back as presses the shared button handling can time.
  Future<void> _press(ControllerButton button, WattbikePress press) async {
    switch (press) {
      case WattbikePress.click:
        await handleButtonsClicked([button]);
        await handleButtonsClicked([]);
      case WattbikePress.doubleClick:
        for (var i = 0; i < 2; i++) {
          await handleButtonsClicked([button]);
          await handleButtonsClicked([]);
        }
      case WattbikePress.longPress:
        await handleButtonsClicked([button], longPress: true);
        await handleButtonsClicked([], longPress: true);
    }
  }

  @override
  Future<void> disconnect() {
    _gear = null;
    _otherFrames = 0;
    trainer?.reportTrainerOwnGear(null);
    return super.disconnect();
  }

  static String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
}

enum WattbikePress { click, doubleClick, longPress }

/// One frame from the bike's notify characteristic:
/// `[sequence, model, command, payload…]`.
sealed class WattbikeFrame {
  const WattbikeFrame();

  static const _buttonCommand = 0xC9;
  static const _gearCommand = 0xB6;

  static const _buttons = {
    0x01: WattbikeAtomButtons.action,
    0x02: WattbikeAtomButtons.plus,
    0x04: WattbikeAtomButtons.minus,
  };

  static const _presses = {
    0x01: WattbikePress.click,
    0x02: WattbikePress.doubleClick,
    0x04: WattbikePress.longPress,
  };

  /// The frame [bytes] carry, or null for anything else: ride data, other
  /// replies, or too short to read.
  static WattbikeFrame? parse(Uint8List bytes) {
    if (bytes.length < 4) return null;
    switch (bytes[2]) {
      case _buttonCommand:
        if (bytes.length < 5) return null;
        final button = _buttons[bytes[3]];
        final press = _presses[bytes[4]];
        if (button == null || press == null) return null;
        return WattbikeButtonFrame(button, press);
      case _gearCommand:
        final gear = bytes[3];
        return gear == 0 ? null : WattbikeGearFrame(gear);
      default:
        return null;
    }
  }
}

class WattbikeButtonFrame extends WattbikeFrame {
  const WattbikeButtonFrame(this.button, this.press);

  final ControllerButton button;
  final WattbikePress press;
}

class WattbikeGearFrame extends WattbikeFrame {
  const WattbikeGearFrame(this.gear);

  final int gear;
}

class WattbikeAtomConstants {
  static const String SERVICE_UUID = 'b4cc1223-bc02-4cae-adb9-1217ad2860d1';
  static const String NOTIFY_CHARACTERISTIC_UUID = 'b4cc1224-bc02-4cae-adb9-1217ad2860d1';

  /// The advertised name is `WattbikeAtom<serial>`.
  static bool matchesName(String name) {
    final upper = name.toUpperCase();
    return upper.startsWith('WATTBIKEATOM') || upper.startsWith('WATTBIKE ATOM');
  }

  /// 22 gears unless the rider set up fewer or more in the Wattbike app; a
  /// higher gear widens the range.
  static TrainerOwnGear trainerOwnGear(int gear) => TrainerOwnGear(gear: gear, min: 1, max: gear > 22 ? gear : 22);
}

class WattbikeAtomButtons {
  static const ControllerButton action = ControllerButton(
    'wattbikeAction',
    action: InGameAction.select,
    icon: LucideIcons.circle,
    color: Colors.red,
  );
  static const ControllerButton plus = ControllerButton(
    'wattbikePlus',
    action: InGameAction.shiftUp,
    icon: LucideIcons.plus,
    color: Colors.black,
  );
  static const ControllerButton minus = ControllerButton(
    'wattbikeMinus',
    action: InGameAction.shiftDown,
    icon: LucideIcons.minus,
    color: Colors.black,
  );

  static const List<ControllerButton> values = [action, plus, minus];
}
