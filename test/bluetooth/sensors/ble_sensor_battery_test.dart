import 'dart:typed_data';

import 'package:bike_control/bluetooth/ble.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_heart_rate_device.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_sensor_device.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart'
    show FakePeripheral, FakeUniversalBlePlatform;
import 'package:bike_control/services/sensors/ble_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_battery_alerts.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

final _battery = BleUuid.DEVICE_INFORMATION_CHARACTERISTIC_BATTERY_LEVEL.toLowerCase();

List<BleService> _services({required bool batteryNotifies}) => [
  BleService(BleSensorSource.heartRateServiceUuid, [
    BleCharacteristic(BleSensorSource.heartRateMeasurementUuid, [CharacteristicProperty.notify], []),
  ]),
  BleService(BleUuid.DEVICE_BATTERY_SERVICE_UUID.toLowerCase(), [
    BleCharacteristic(_battery, [
      CharacteristicProperty.read,
      if (batteryNotifies) CharacteristicProperty.notify,
    ], []),
  ]),
];

void main() {
  core.actionHandler = StubActions();
  late FakeUniversalBlePlatform ble;
  late FakePeripheral strap;
  late List<(String, int)> alerts;

  Future<BleHeartRateDevice> connected(String id, {required bool batteryNotifies, required int battery}) async {
    ble = FakeUniversalBlePlatform();
    strap = FakePeripheral(
      deviceId: id,
      name: 'TICKR',
      services: _services(batteryNotifies: batteryNotifies),
    );
    strap.readValues[_battery] = Uint8List.fromList([battery]);
    ble.addPeripheral(strap);
    UniversalBle.setInstance(ble);
    await core.settings.setSensorAutoConnect(id, true);
    final device = BleHeartRateDevice(BleDevice(deviceId: id, name: 'TICKR'));
    addTearDown(device.disconnect);
    await device.connect();
    return device;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    alerts = [];
    core.sensorBatteryAlerts = SensorBatteryAlerts(notify: (name, level) => alerts.add((name, level)));
  });

  test('a low battery read at connect alerts the rider', () async {
    final device = await connected('hr-low', batteryNotifies: true, battery: 12);

    expect(device.batteryLevel, 12);
    expect(alerts, [('TICKR', 12)]);
  });

  test('a healthy battery at connect stays quiet', () async {
    await connected('hr-ok', batteryNotifies: true, battery: 80);

    expect(alerts, isEmpty);
  });

  test('subscribes to battery updates and follows them during the ride', () async {
    final device = await connected('hr-notify', batteryNotifies: true, battery: 40);
    expect(strap.subscriptions, contains(_battery));

    await device.processCharacteristic(_battery.toUpperCase(), Uint8List.fromList([14]));

    expect(device.batteryLevel, 14);
    expect(alerts, [('TICKR', 14)]);
  });

  test('a battery update never reaches the heart rate parser', () async {
    final device = await connected('hr-parse', batteryNotifies: true, battery: 40);

    await device.processCharacteristic(_battery, Uint8List.fromList([0x00, 99]));

    expect(device.source.readingFor(device.source.provides.single).value, isNull);
  });

  test('a sensor that cannot notify its battery is read again every few minutes', () {
    fakeAsync((async) {
      late BleHeartRateDevice device;
      connected('hr-poll', batteryNotifies: false, battery: 40).then((d) => device = d);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      expect(device.batteryLevel, 40);
      expect(strap.subscriptions, isNot(contains(_battery)));

      strap.readValues[_battery] = Uint8List.fromList([10]);
      async.elapse(bleSensorBatteryPollInterval);

      expect(device.batteryLevel, 10);
      expect(alerts, [('TICKR', 10)]);

      device.disconnect();
      async.flushMicrotasks();
      strap.readValues[_battery] = Uint8List.fromList([5]);
      async.elapse(bleSensorBatteryPollInterval * 2);
      expect(device.batteryLevel, 10, reason: 'polling stops once the sensor is disconnected');
    });
  });
}
