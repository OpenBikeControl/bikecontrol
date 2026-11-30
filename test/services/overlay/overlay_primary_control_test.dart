import 'package:bike_control/services/overlay/overlay_primary_control.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// The −/+ of the overlays and the Live Activity.
void main() {
  late FitnessBikeDefinition def;
  late ZoneModeController zone;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    zone = ZoneModeController(() => prefs, proEnabled: () => true);
    def = FitnessBikeDefinition(
      connectedDevice: BleDevice(deviceId: 't', name: 'T'),
      connectedDeviceServices: const <BleService>[],
      data: ValueNotifier<String>(''),
    );
  });

  tearDown(() => def.dispose());

  test('in SIM they shift', () {
    adjustOverlayPrimary(def, increment: true, zone: zone);
    expect(def.currentGear.value, FitnessBikeDefinition.defaultNeutralGear + 1);
  });

  test('in ERG they step the target', () {
    def.setManualErgPower(150);
    adjustOverlayPrimary(def, increment: true, zone: zone);
    expect(def.ergTargetPower.value, 155);
  });

  test('while Zone mode holds a limit they leave the trainer alone, like the overlay and Ride show them', () {
    def.setTargetGear(10);
    def.setManualErgPower(150);
    zone.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    adjustOverlayPrimary(def, increment: true, zone: zone);
    adjustOverlayPrimary(def, increment: false, zone: zone);
    adjustOverlayPrimary(def, increment: false, zone: zone);
    expect(def.ergTargetPower.value, 150);
    expect(def.isManualErg, isTrue);
    expect(def.currentGear.value, 10);
  });
}
