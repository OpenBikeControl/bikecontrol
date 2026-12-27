import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show ZwiftButtonPhase;
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show propPrefs;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickV2 _click() =>
    ZwiftClickV2(BleDevice(deviceId: 'unlock-status-click', name: 'Zwift Click'))..isConnected = true;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(core.settings.prefs);
    screenshotMode = false;
    core.actionHandler = StubActions();
    await core.settings.setClickV2OnboardingDone(true);
    await core.settings.setUnlockWithZwift(true);
  });

  test('cached unlock and presses leave status unconfirmed', () async {
    final click = _click();
    propPrefs.setZwiftClickV2LastUnlock(click.scanResult.deviceId, DateTime.now());
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.buttonState.value.phase, ZwiftButtonPhase.checking);
    expect(click.setupNeed, isNull);
  });

  testWidgets('a possible cutoff waits for confirmation and times out without guessing', (tester) async {
    final click = _click();
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    click.debugApplyButtonReport((locked: false, nextCheckAt: deadline, possibleLockAt: deadline));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.expiring);
    expect(click.buttonState.value.active, isTrue);
    expect(click.setupNeed, isNull);
    await tester.pump(const Duration(seconds: 5));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);
    await tester.pump(const Duration(seconds: 11));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.unavailable);
    expect(click.setupNeed, isNull);
    expect(click.isPersistedUnlocked, isFalse);
  });

  testWidgets('only a reported lock requires setup and a later report supersedes it', (tester) async {
    final click = _click();
    final other = _click();
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    final active = (locked: false, nextCheckAt: deadline, possibleLockAt: null);
    final locked = (locked: true, nextCheckAt: deadline, possibleLockAt: null);
    click.debugApplyButtonReport(active);
    expect(click.buttonState.value.phase, ZwiftButtonPhase.active);
    expect(click.buttonState.value.deadline, deadline);
    click.debugApplyButtonReport(locked);
    expect(click.buttonState.value.phase, ZwiftButtonPhase.locked);
    expect(click.buttonState.value.deadline, isNull);
    expect(click.setupNeed, DeviceSetupNeed.unlock);
    expect(other.buttonState.value.phase, ZwiftButtonPhase.checking);
    await tester.pump(const Duration(seconds: 6));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.locked);
    click.debugApplyButtonReport(active);
    expect(click.setupNeed, isNull);
    await tester.pump(const Duration(seconds: 6));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);
    // Stays in verifying past 10 s while the controller runs its ~30 s challenge wait.
    await tester.pump(const Duration(seconds: 30));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);
    await tester.pump(const Duration(seconds: 15));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.unavailable);
  });

  testWidgets('a long countdown allows for Click V2 clock drift and ff03 extends verifying', (tester) async {
    final click = _click();
    final deadline = DateTime.now().add(const Duration(seconds: 514));
    click.debugApplyButtonReport((locked: false, nextCheckAt: deadline, possibleLockAt: null));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.active);

    // At deadline + 46 s (measured Click V2 ~9% clock drift), still verifying.
    await tester.pump(const Duration(seconds: 514 + 46));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);

    // Receiving 0xFF 0x03 refreshes the ~40 s reply wait.
    await click.processCharacteristic(
      ZwiftConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID,
      Uint8List.fromList([0xff, 0x03, 0x00, 0x01]),
    );
    await tester.pump(const Duration(seconds: 35));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);

    await tester.pump(const Duration(seconds: 6));
    expect(click.buttonState.value.phase, ZwiftButtonPhase.unavailable);
  });
}
