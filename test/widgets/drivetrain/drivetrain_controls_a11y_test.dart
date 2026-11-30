import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/drivetrain/drivetrain_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../widget_snapshot.dart';

// The shift buttons are drawn circles inside a ghost button: without a label a
// screen reader announced two anonymous "button"s, and the home card's
// compact circles were a 40 px target.
Future<void> main() async {
  await ensureSnapshotHarness();

  final device = ProxyDevice(
    BleDevice(
      deviceId: 'kickr-a11y',
      name: 'KICKR CORE',
      services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
    ),
  )..services = [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])];

  FitnessBikeDefinition definition() => FitnessBikeDefinition(
    connectedDevice: device.scanResult,
    connectedDeviceServices: device.services!,
    data: ValueNotifier(''),
  )..setMaxGear(24);

  for (final compact in [true, false]) {
    for (final width in [390.0, 900.0]) {
      testWidgets('shift buttons are labelled, >= 48 px targets (compact card: $compact, ${width.toInt()} px)', (tester) async {
        final def = definition();
        final handle = tester.ensureSemantics();
        await captureWidget(
          tester,
          name: 'drivetrain_controls_a11y',
          width: width,
          settle: false,
          builder: (_) => DrivetrainControls(definition: def, compact: compact),
        );
        final before = def.currentGear.value;
        expect(find.semantics.byLabel('Shift Up'), isSemantics(isButton: true, hasTapAction: true));
        expect(find.semantics.byLabel('Shift Down'), isSemantics(isButton: true, hasTapAction: true));
        tester.semantics.tap(find.semantics.byLabel('Shift Up'));
        expect(def.currentGear.value, before + 1);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  }

  // Riding the trainer app's gears, the app sets the gear: −/+ go to it as a
  // controller's presses would, and the bridge's own gear does not move here.
  testWidgets('following the app, + does not shift the bridge and the ring toggle is gone', (tester) async {
    core.actionHandler = StubActions();
    final def = definition()
      ..setFrontShiftEnabled(true)
      ..followAppGearRatio = () => true;
    await captureWidget(
      tester,
      name: 'drivetrain_controls_follow_app',
      width: 390,
      settle: false,
      builder: (_) => DrivetrainControls(definition: def),
    );
    final handle = tester.ensureSemantics();
    final before = def.currentGear.value;
    tester.semantics.tap(find.semantics.byLabel('Shift Up'));
    await tester.pump();
    expect(def.currentGear.value, before);
    expect(find.byType(FrontRingToggle), findsNothing);
    handle.dispose();
  });

  // While Zone mode holds a limit, −/+ and the ring move the gear the rider
  // gets back at the hand-back; the trainer stays on the hold.
  testWidgets('during a Zone mode hold, + and the ring toggle keep ERG', (tester) async {
    final def = definition()
      ..setChainringTeeth(34, 50)
      ..setFrontShiftEnabled(true)
      ..setTargetGear(10)
      ..setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    addTearDown(() => core.zoneMode.status.value = const ZoneModeStatus.off());
    await captureWidget(
      tester,
      name: 'drivetrain_controls_zone_hold',
      width: 390,
      settle: false,
      builder: (_) => DrivetrainControls(definition: def),
    );
    final handle = tester.ensureSemantics();
    tester.semantics.tap(find.semantics.byLabel('Shift Up'));
    await tester.pump();
    expect(def.currentGear.value, 11);
    expect(def.trainerMode.value, TrainerMode.ergMode);
    await tester.tap(find.byType(FrontRingToggle));
    await tester.pump();
    expect(def.frontRing.value, FrontRing.large);
    expect(def.trainerMode.value, TrainerMode.ergMode);
    expect(def.ergTargetPower.value, 150);
    handle.dispose();
  });
}
