import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const on = {OverlayField.bikeGear};
  const cogs = [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30, 34];

  FitnessBikeDefinition trainer() => FitnessBikeDefinition(
    connectedDevice: BleDevice(
      name: 'KICKR CORE',
      deviceId: '00:11:22:33:44:55',
      services: [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
    ),
    connectedDeviceServices: [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])],
    data: ValueNotifier(''),
  );

  /// The definition set up the way ProxyDevice applies a config "Like my
  /// bike" made.
  FitnessBikeDefinition riding(BikeDrivetrain d) {
    final def = trainer()..setMaxGear(d.cogs.length);
    if (d.hasFrontRings) def.setChainringTeeth(d.chainrings.last, d.chainrings.first, middle: d.middleRing);
    def.setFrontShiftEnabled(d.hasFrontRings);
    def.setGearRatios(d.ratios);
    return def;
  }

  test('a 2× names the ring and cog the rider is in, and follows the shifts', () {
    final d = BikeDrivetrain.tryCreate([50, 34], cogs)!;
    final def = riding(d);
    def.setTargetGear(7);
    expect(bikeGearLabel(def, d, fields: on), '34×17');
    def.toggleFrontChainring();
    expect(bikeGearLabel(def, d, fields: on), '50×17');
    def.shiftUp();
    expect(bikeGearLabel(def, d, fields: on), '50×15');
  });

  test('a 3× names each of its rings', () {
    final d = BikeDrivetrain.tryCreate([50, 39, 30], cogs)!;
    final def = riding(d)..setTargetGear(7);
    final labels = <String?>[];
    for (var i = 0; i < 3; i++) {
      labels.add(bikeGearLabel(def, d, fields: on));
      def.toggleFrontChainring();
    }
    expect(labels, ['30×17', '39×17', '50×17']);
  });

  test('a 1× on its one ring', () {
    final d = BikeDrivetrain.tryCreate([42], cogs)!;
    final def = riding(d)..setTargetGear(1);
    expect(bikeGearLabel(def, d, fields: on), '42×34');
  });

  test('none without "Like my bike", or once the gears were changed', () {
    final d = BikeDrivetrain.tryCreate([42], cogs)!;
    final def = riding(d);
    expect(bikeGearLabel(def, null, fields: on), isNull);
    def.setGearRatio(3, 1.5);
    expect(bikeGearLabel(def, d, fields: on), isNull);
    expect(bikeGearLabel(trainer(), d, fields: on), isNull, reason: 'stock gears');
  });

  test('the gear number unless the rider switched chainring × cog on', () {
    final d = BikeDrivetrain.tryCreate([50, 34], cogs)!;
    final def = riding(d)..setTargetGear(7);
    expect(bikeGearLabel(def, d, fields: const {OverlayField.power}), isNull);
    expect(bikeGearLabel(def, d, fields: on), '34×17');
  });
}
