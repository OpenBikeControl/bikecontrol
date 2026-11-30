import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/gear_shift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// Records what would go on to the trainer app instead of sending it.
class _RecordingActions extends StubActions {
  final List<InGameAction> sent = [];

  @override
  Future<ActionResult> performInGameAction(InGameAction action, {String source = 'frontShiftCombo'}) async {
    sent.add(action);
    return NotHandled('', button: null);
  }
}

// Every on-screen shift (home card, drivetrain page, overlays) takes one path:
// riding the trainer app's gears, a shift is the app's to make, and the
// virtual front ring is not the rider's to toggle.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  core.actionHandler = StubActions();

  final device = ProxyDevice(
    BleDevice(
      deviceId: 'kickr-gear-shift',
      name: 'KICKR CORE',
      services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
    ),
  )..services = [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])];

  FitnessBikeDefinition definition({required bool follows}) =>
      FitnessBikeDefinition(
          connectedDevice: device.scanResult,
          connectedDeviceServices: device.services!,
          data: ValueNotifier(''),
        )
        ..setMaxGear(24)
        ..setFrontShiftEnabled(true)
        ..followAppGearRatio = () => follows;

  late _RecordingActions actions;
  setUp(() => core.actionHandler = actions = _RecordingActions());

  test('own gears: a shift moves the bridge and nothing goes to the app', () {
    final def = definition(follows: false);
    final before = def.currentGear.value;
    shiftGear(def, up: true, source: 'test');
    expect(def.currentGear.value, before + 1);
    shiftGear(def, up: false, source: 'test');
    expect(def.currentGear.value, before);
    expect(actions.sent, isEmpty);
  });

  test('following the app: a shift goes to the app, the bridge gear stays', () {
    final def = definition(follows: true);
    final before = def.currentGear.value;
    shiftGear(def, up: true, source: 'test');
    shiftGear(def, up: false, source: 'test');
    expect(def.currentGear.value, before);
    expect(actions.sent, [InGameAction.shiftUp, InGameAction.shiftDown]);
  });

  test('following the app in ERG: the shift stays local, like a controller press', () {
    final def = definition(follows: true)..trainerModeForTesting = TrainerMode.ergMode;
    final before = def.currentGear.value;
    shiftGear(def, up: true, source: 'test');
    expect(def.currentGear.value, before + 1);
    expect(actions.sent, isEmpty);
  });

  test('the ring toggle is hidden and inert while following the app', () {
    final own = definition(follows: false);
    expect(showsFrontRingToggle(own), isTrue);
    final ownRing = own.frontRing.value;
    expect(toggleFrontRing(own), isTrue);
    expect(own.frontRing.value, isNot(ownRing));

    final following = definition(follows: true);
    final ring = following.frontRing.value;
    expect(showsFrontRingToggle(following), isFalse);
    expect(toggleFrontRing(following), isFalse);
    expect(following.frontRing.value, ring);
  });
}
