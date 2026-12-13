import 'dart:typed_data';

import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/workout/trainer_metrics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  test('returns null for unknown definition', () {
    expect(TrainerMetrics.fromDefinition(null), isNull);
    expect(TrainerMetrics.fromDefinition(Object()), isNull);
  });

  test('returns null for non-definition values', () {
    expect(TrainerMetrics.fromDefinition(42), isNull);
  });

  test("the trainer's own reading, not the sensor replacing it", () {
    final def = FitnessBikeDefinition(
      connectedDevice: BleDevice(deviceId: 't', name: 'T'),
      connectedDeviceServices: const <BleService>[],
      data: ValueNotifier<String>(''),
    );
    addTearDown(def.dispose);
    // Indoor Bike Data: speed, 88 rpm (in 0.5 rpm), 205 W.
    def.onNotification(
      FitnessBikeDefinition.INDOOR_BIKE_DATA_UUID,
      Uint8List.fromList([0x44, 0x00, 0x00, 0x00, 176, 0, 205, 0]),
    );
    def.setExternalPower(240);

    expect(TrainerMetrics.ownReading(def, SensorQuantity.power), 205);
    expect(TrainerMetrics.ownReading(def, SensorQuantity.cadence), 88);
    expect(TrainerMetrics.ownReading(def, SensorQuantity.heartRate), isNull);
    expect(TrainerMetrics.ownReading(Object(), SensorQuantity.power), isNull);
  });
}
