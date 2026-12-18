// A stored unlock is only a guess: it outlives a Click V2 that was switched off
// and is locked again, and "Mark as Unlocked" stores one without BikeControl
// ever seeing the unlock. Such a controller connects fine but never sends a
// press, and must not be reported as unlocked for the rest of the day — see
// [ZwiftUnlock.isUnlockedForStatus].
import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show zwiftLockedPressWindow, zwiftUnlockProofWindow;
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

  final longAgo = DateTime.now().subtract(zwiftUnlockProofWindow * 2);

  test('stored unlock, just connected: given the benefit of the doubt', () {
    final click = _click()..debugStartUnlockProof(DateTime.now());
    propPrefs.setZwiftClickV2LastUnlock(click.scanResult.deviceId, DateTime.now());
    expect(click.isUnlockedForStatus, isTrue);
    expect(click.setupNeed, isNull);
  });

  test('stored unlock, no press came through after the proof window: not unlocked, a press is asked for', () {
    final click = _click()..debugStartUnlockProof(longAgo);
    propPrefs.setZwiftClickV2LastUnlock(click.scanResult.deviceId, DateTime.now());
    expect(click.isUnlockedForStatus, isFalse);
    expect(click.unlockAwaitsPress, isTrue);
    expect(click.setupNeed, DeviceSetupNeed.confirmUnlock, reason: 'it most likely works: not called locked');
  });

  test('marked as unlocked by hand, no press came through: not unlocked, a press is asked for', () {
    final click = _click()..debugStartUnlockProof(longAgo);
    click.markUnlockedManually();
    click.debugStartUnlockProof(longAgo);
    expect(click.isUnlockedForStatus, isFalse);
    expect(click.setupNeed, DeviceSetupNeed.confirmUnlock);
  });

  test('a press this connection proves the stored unlock', () async {
    final click = _click()..debugStartUnlockProof(longAgo);
    propPrefs.setZwiftClickV2LastUnlock(click.scanResult.deviceId, DateTime.now());
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.isUnlockedForStatus, isTrue);
    expect(click.setupNeed, isNull);
  });

  test('Zwift unlocking it this connection proves it', () {
    final click = _click()..debugStartUnlockProof(longAgo);
    propPrefs.setZwiftClickV2LastUnlock(click.scanResult.deviceId, DateTime.now());
    click.isUnlocked.value = true;
    expect(click.isUnlockedForStatus, isTrue);
  });

  test('"Mark as Unlocked" starts a fresh proof window', () {
    final click = _click()..debugStartUnlockProof(longAgo);
    click.markUnlockedManually();
    expect(click.isUnlockedForStatus, isTrue);
  });

  test('no stored unlock: locked, press or not', () async {
    final click = _click()..debugStartUnlockProof(DateTime.now());
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.isUnlockedForStatus, isFalse);
    expect(click.unlockAwaitsPress, isFalse);
  });

  test('no stored unlock: locked, and Zwift is what it takes', () {
    final click = _click()..debugStartUnlockProof(longAgo);
    expect(click.setupNeed, DeviceSetupNeed.unlock);
  });

  // Unlocked straight in the Zwift app (BikeControl closed meanwhile), then
  // back in BikeControl: there is no stored unlock, yet the presses come
  // through. A locked controller only sends for its first minute or so, so a
  // press well past that is proof — without it the card says "locked" and the
  // rider goes back to Zwift in a loop.
  test('no stored unlock, a press long after connecting: recorded as likely unlocked', () async {
    final click = _click()..debugStartUnlockProof(DateTime.now().subtract(zwiftLockedPressWindow * 2));
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.isPersistedUnlocked, isTrue);
    expect(click.isLikelyUnlocked, isTrue, reason: 'when Zwift unlocked it is a guess');
    expect(click.isUnlockedForStatus, isTrue);
    expect(click.setupNeed, isNull);
  });

  test('no stored unlock, a press right after a late start proves nothing', () async {
    final click = _click()
      ..debugStartUnlockProof(DateTime.now().subtract(zwiftLockedPressWindow * 2))
      ..initializationTime = DateTime.now().subtract(zwiftLockedPressWindow ~/ 2);
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.isPersistedUnlocked, isFalse);
    expect(click.setupNeed, DeviceSetupNeed.unlock);
  });

  test('no stored unlock, a press right after connecting proves nothing', () async {
    final click = _click()..debugStartUnlockProof(DateTime.now().subtract(zwiftLockedPressWindow ~/ 2));
    await click.handleButtonsClicked([ZwiftButtons.a]);
    expect(click.isPersistedUnlocked, isFalse);
    expect(click.setupNeed, DeviceSetupNeed.unlock);
  });
}
