import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/prop.dart' show LogLevel;

/// Decides when a sensor's battery is worth telling the rider about: once,
/// when a power meter, heart rate strap or cadence sensor reports
/// [lowThreshold] % or less — not again as it drains further, wobbles a
/// percent back up, or reconnects. A reading of [rearmLevel] % or more (a
/// fresh battery, a recharge) arms the alert again.
///
/// Keyed by the BLE device id and kept for the app session only: a rider who
/// starts tomorrow's ride on the same low battery hears about it again.
class SensorBatteryAlerts {
  SensorBatteryAlerts({required this.notify});

  /// At or below this, the rider gets the alert.
  static const int lowThreshold = 15;

  /// At or above this, the alert is armed again.
  static const int rearmLevel = 30;

  /// Tells the rider; [name] is the sensor's display name.
  final void Function(String name, int level) notify;

  final Set<String> _alerted = {};

  void report({required String deviceId, required String name, required int level}) {
    if (level < 0 || level > 100) return;
    if (level >= rearmLevel) {
      _alerted.remove(deviceId);
      return;
    }
    if (level > lowThreshold) return;
    if (!_alerted.add(deviceId)) return;
    notify(name, level);
  }
}

/// The rider-facing half of [SensorBatteryAlerts]: a warning toast in the app
/// and a system notification, since the app is usually behind the trainer
/// app mid-ride.
void showSensorBatteryLow(String name, int level) {
  final text = AppLocalizations.current.sensorBatteryLow(name, level);
  core.connection.signalNotification(
    AlertNotification(LogLevel.LOGLEVEL_WARNING, text, replaceKey: 'sensor-battery-$name'),
  );
  if (kIsWeb) return;
  core.flutterLocalNotificationsPlugin.show(
    id: 1343,
    title: AppLocalizations.current.sensorBatteryLowTitle,
    body: text,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails('SensorBattery', 'Sensor battery'),
      iOS: DarwinNotificationDetails(presentAlert: true, presentSound: false),
      macOS: DarwinNotificationDetails(presentAlert: true, presentSound: false),
    ),
  );
}
