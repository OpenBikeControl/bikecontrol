import 'dart:async';

import 'package:bike_control/bluetooth/ble.dart';
import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/sensors/ble_sensor_source.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

/// How often a sensor whose Battery Level characteristic cannot notify is
/// read again while it is connected.
const Duration bleSensorBatteryPollInterval = Duration(minutes: 5);

/// Marks a [BluetoothDevice] as a standards-compliant BLE sensor that owns a
/// [BleSensorSource] — a heart rate strap, a cadence sensor, or a power
/// meter (`BleHeartRateDevice`, `BleCadenceDevice`, `BlePowerDevice`).
///
/// [Connection] and `SensorQuantitySelector` need to reach ANY sensor of
/// this shape without caring which concrete type it is. Before this existed,
/// both were gated on `is! BleHeartRateDevice` specifically — which meant a
/// cadence sensor or power meter could be discovered and classified by
/// `BluetoothDevice.fromScanResult`, but could never actually be connected
/// (nothing listed it as selectable) and, even if something else had
/// connected it, its source would never reach `SensorHub` (the registration
/// gate dropped it). A second `is BleCadenceDevice || is BlePowerDevice`
/// check would have papered over that specific gap while leaving the exact
/// same trap for the next sensor type; a shared interface does not.
mixin BleSensorDevice on BluetoothDevice {
  /// The source this device feeds. Parsing and hub registration live on the
  /// source; this device is transport only (connect, subscribe, hand bytes
  /// off) — see the source's own doc comment.
  BleSensorSource get source;

  /// The one auto-connect rule for every BLE sensor: the rider's persisted
  /// per-device consent (`Settings.getSensorAutoConnect`, set when they pick
  /// it in the grid) — AND something to serve it to. Consent survives a kill
  /// → relaunch, and in sensors-only mode there is no bridge, so without
  /// the second half every relaunch would grab the strap (most allow one
  /// connection) away from the rider's watch with Broadcast off and nothing
  /// advertised. Trainer mode is unchanged: the bridge relies on the
  /// launch-time reconnect. Spec, Global Constraint: "Nothing connects a
  /// source unless it would be served."
  ///
  /// "Broadcast on" includes a `turnOn` still underway
  /// (`BroadcastController.isEngaging`): the switch connects its sources
  /// before it flips `isOn`, and that connect comes through here.
  bool get sensorAutoConnectAllowed {
    if (!core.settings.getSensorAutoConnect(device.deviceId)) return false;
    if (!core.settings.getSensorsOnlyMode() || core.connection.isBridgeRunning) return true;
    final broadcast = core.connection.broadcast;
    return broadcast != null && (broadcast.isOn.value || broadcast.isEngaging);
  }

  /// A sensor whose connect keeps failing (or that connects and drops right
  /// away) must give up instead of looping. Straps are single-link hardware
  /// and, on iOS, every app shares one BLE link to them: an endless retry
  /// loop here keeps knocking the strap off the trainer app too. Picking the
  /// sensor again (`Connection.connectDevice`) or the alert's Reconnect
  /// button starts a fresh streak.
  @override
  int get maxAutoConnectAttempts => 3;

  @override
  String? get connectionGuidance => AppLocalizations.current.bleSensorConnectGuidance;

  Timer? _batteryPoll;

  /// `BluetoothDevice.connect` reads the battery once. A sensor is on for the
  /// whole ride, so this keeps following it: through notifications where the
  /// sensor sends them, else by reading it again every
  /// [bleSensorBatteryPollInterval].
  @override
  Future<void> connect() async {
    await super.connect();
    if (services == null) return;
    final batteryService = services!.firstOrNullWhere(
      (s) => s.uuid.toLowerCase() == BleUuid.DEVICE_BATTERY_SERVICE_UUID.toLowerCase(),
    );
    final battery = batteryService?.characteristics.firstOrNullWhere(
      (c) => c.uuid.toLowerCase() == BleUuid.DEVICE_INFORMATION_CHARACTERISTIC_BATTERY_LEVEL.toLowerCase(),
    );
    if (batteryService == null || battery == null) return;
    if (battery.properties.contains(CharacteristicProperty.notify)) {
      try {
        await UniversalBle.subscribeNotifications(device.deviceId, batteryService.uuid, battery.uuid);
        return;
      } catch (e, s) {
        // Falls back to polling: the level still gets followed.
        await recordError(e, s, context: 'BleSensorDevice battery subscribe ${device.name ?? device.deviceId}');
      }
    }
    if (!battery.properties.contains(CharacteristicProperty.read)) return;
    _batteryPoll?.cancel();
    _batteryPoll = Timer.periodic(bleSensorBatteryPollInterval, (_) async {
      try {
        final data = await readUpstream(batteryService.uuid, battery.uuid);
        if (data.isNotEmpty) updateBatteryLevel(data.first);
      } catch (e, s) {
        // A link that went away gets torn down (and the timer with it) by
        // `disconnect`; anything else would fail every round, so stop.
        _batteryPoll?.cancel();
        _batteryPoll = null;
        await recordError(e, s, context: 'BleSensorDevice battery poll ${device.name ?? device.deviceId}');
      }
    });
  }

  @override
  Future<void> disconnect() async {
    _batteryPoll?.cancel();
    _batteryPoll = null;
    await super.disconnect();
  }

  @override
  void updateBatteryLevel(int level) {
    super.updateBatteryLevel(level);
    core.sensorBatteryAlerts.report(deviceId: device.deviceId, name: source.displayName, level: level);
  }

  /// Handles a Battery Level notification; true when [characteristic] was
  /// one, so the sensor's measurement parser never sees it.
  @protected
  bool handleBatteryNotification(String characteristic, Uint8List bytes) {
    if (characteristic.toLowerCase() != BleUuid.DEVICE_INFORMATION_CHARACTERISTIC_BATTERY_LEVEL.toLowerCase()) {
      return false;
    }
    if (bytes.isNotEmpty) updateBatteryLevel(bytes.first);
    return true;
  }
}
