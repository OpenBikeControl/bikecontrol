// What the Settings tab tells the assistant: what its first row shows
// (whether a trainer app is set up) and the plan.
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/pages/help_assistant/screen_facts.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:bike_control/pages/shell/app_shell.dart' show PlanTier;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  });

  test('Ride V2 support describes a possible lock separately from a routine check', () {
    final ride = ZwiftRide(BleDevice(deviceId: 'ride', name: 'Zwift Ride'))
      ..isConnected = true
      ..firmwareVersion = '1.3.0';
    final deadline = DateTime(2026, 1, 1, 12);
    ride.buttonState.value = ZwiftButtonState(ZwiftButtonPhase.expiring, deadline: deadline);
    expect(controllerState(ride), containsAll(['firmware 1.3.0', 'buttons active', 'possible lock at $deadline']));
    ride.buttonState.value = ZwiftButtonState(ZwiftButtonPhase.active, deadline: deadline);
    expect(controllerState(ride), contains('next check at $deadline'));
    expect(controllerState(ride), isNot(contains('possible lock at $deadline')));
    ride.isConnected = false;
    expect(controllerState(ride), isNot(contains('buttons active')));
  });

  test('Settings without a trainer app: says the trainer app is not set up, and the plan', () {
    final facts = settingsFacts(plan: () => PlanTier.base);
    expect(facts, contains('Trainer app & connection: not set up'));
    expect(facts.last, 'Plan: base');
  });
}
