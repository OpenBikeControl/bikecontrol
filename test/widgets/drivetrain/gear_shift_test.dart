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
// it moves the bridge's gear, never a press to the trainer app.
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

  FitnessBikeDefinition definition() =>
      FitnessBikeDefinition(
          connectedDevice: device.scanResult,
          connectedDeviceServices: device.services!,
          data: ValueNotifier(''),
        )
        ..setMaxGear(24)
        ..setFrontShiftEnabled(true);

  late _RecordingActions actions;
  setUp(() => core.actionHandler = actions = _RecordingActions());

  test('a shift moves the bridge and nothing goes to the app', () {
    final def = definition();
    final before = def.currentGear.value;
    shiftGear(def, up: true, source: 'test');
    expect(def.currentGear.value, before + 1);
    shiftGear(def, up: false, source: 'test');
    expect(def.currentGear.value, before);
    expect(actions.sent, isEmpty);
  });

  test('the ring toggle shows and switches the virtual chainring', () {
    final def = definition();
    expect(showsFrontRingToggle(def), isTrue);
    final ring = def.frontRing.value;
    expect(toggleFrontRing(def), isTrue);
    expect(def.frontRing.value, isNot(ring));
  });
}
