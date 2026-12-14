import 'package:bike_control/services/sensors/sensor_battery_alerts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<(String, int)> sent;
  late SensorBatteryAlerts alerts;

  setUp(() {
    sent = [];
    alerts = SensorBatteryAlerts(notify: (name, level) => sent.add((name, level)));
  });

  test('a healthy battery stays quiet', () {
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 80);
    alerts.report(deviceId: 'pm', name: 'Assioma', level: SensorBatteryAlerts.lowThreshold + 1);

    expect(sent, isEmpty);
  });

  test('alerts once when the battery reaches the threshold', () {
    alerts.report(deviceId: 'pm', name: 'Assioma', level: SensorBatteryAlerts.lowThreshold);

    expect(sent, [('Assioma', SensorBatteryAlerts.lowThreshold)]);
  });

  test('a battery draining further, or a reconnect, does not alert again', () {
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 15);
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 12);
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 16); // reading wobbles back up
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 9);

    expect(sent, [('Assioma', 15)]);
  });

  test('each sensor gets its own alert', () {
    alerts.report(deviceId: 'pm', name: 'Assioma', level: 10);
    alerts.report(deviceId: 'hr', name: 'TICKR', level: 5);

    expect(sent, [('Assioma', 10), ('TICKR', 5)]);
  });

  test('a fresh battery re-arms the alert', () {
    alerts.report(deviceId: 'hr', name: 'TICKR', level: 10);
    alerts.report(deviceId: 'hr', name: 'TICKR', level: 100);
    alerts.report(deviceId: 'hr', name: 'TICKR', level: 14);

    expect(sent, [('TICKR', 10), ('TICKR', 14)]);
  });

  test('ignores values outside 0-100', () {
    alerts.report(deviceId: 'hr', name: 'TICKR', level: 255);
    alerts.report(deviceId: 'hr', name: 'TICKR', level: -1);

    expect(sent, isEmpty);
  });
}
