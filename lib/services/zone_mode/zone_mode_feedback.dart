import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/prop.dart' show LogLevel;

/// How the rider hears and sees Zone mode at work: the chime (when Zone
/// mode's sound is on), the phone's buzz (with shift haptics), a toast in
/// the app, and a system notification while BikeControl is in the
/// background — the rider is watching something else.
abstract final class ZoneModeFeedback {
  /// One toast and one notification at a time: the newest replaces the last.
  static const String alertKey = 'zone-mode';
  static const int notificationId = 1342;

  static void stepIn(ZoneEdge edge, int watts) {
    final l = AppLocalizations.current;
    final message = edge == ZoneEdge.floor ? l.zoneAlertBelow(watts) : l.zoneAlertAbove(watts);
    _cue(stepIn: true);
    core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_INFO, message, replaceKey: alertKey));
    if (_inBackground) _notify(l.zoneModeTitle, message);
  }

  static void handBack() {
    final l = AppLocalizations.current;
    _cue(stepIn: false);
    core.connection.signalNotification(
      AlertNotification(LogLevel.LOGLEVEL_INFO, l.zoneAlertBack, replaceKey: alertKey),
    );
    if (_inBackground) _notify(l.zoneModeTitle, l.zoneAlertBack);
  }

  static bool get _inBackground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state != null && state != AppLifecycleState.resumed;
  }

  static void _cue({required bool stepIn}) {
    core.shiftFeedback.zone(stepIn: stepIn, sound: core.zoneMode.config.sound).catchError((Object e, StackTrace s) {
      recordError(e, s, context: 'ZoneMode.cue');
    });
  }

  static void _notify(String title, String body) {
    core.flutterLocalNotificationsPlugin
        .show(
          id: notificationId,
          title: title,
          body: body,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('ZoneMode', 'Zone mode'),
            // The chime already plays; the notification stays silent.
            iOS: DarwinNotificationDetails(presentAlert: true, presentSound: false),
          ),
        )
        .catchError((Object e, StackTrace s) {
          recordError(e, s, context: 'ZoneMode.notify');
        });
  }
}
