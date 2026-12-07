import 'package:bike_control/utils/actions/remote.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/kinomap.dart';
import 'package:bike_control/utils/keymap/apps/smart_trainer_apps.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/utils/trainer_setup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kinomap pairs its trainer over Bluetooth FTMS only (its help center
/// documents Bluetooth pairing alone; nothing on Wi-Fi/Direct Connect, Zwift
/// controllers or OpenBikeControl). A rider who picked another app and turned
/// on the Zwift controller emulation got its "KICKR BIKE PRO" advertisement
/// in place of the Bridge's FTMS one, and Kinomap found nothing to pair.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = RemoteActions();
  });

  test('is offered in the trainer-app chooser', () {
    expect(SupportedApp.supportedApps.whereType<Kinomap>(), hasLength(1));
  });

  test('offers no controller connection, so the Zwift emulation stays off', () async {
    final app = Kinomap();
    expect(app.connections, isEmpty);
    expect(app.keymap.keyPairs, isEmpty);
    for (final method in AppConnectionMethod.values) {
      expect(app.supports(method), isFalse, reason: '$method must not be offered for Kinomap');
    }

    // Even with the emulator switched on from an earlier app, it must not run
    // and take over the one Bluetooth advertisement.
    await core.settings.setZwiftBleEmulatorEnabled(true);
    await applyTrainerAppSelection(app);
    expect(core.logic.showZwiftBleEmulator, isFalse);
    expect(core.logic.isZwiftBleEnabled, isFalse);
  });

  test('virtual shifting is Bluetooth-only, on another device', () {
    final app = Kinomap();
    expect(app.virtualShiftingTransports, {TrainerConnectionType.bluetooth});
    expect(app.acceptsSimulatedInput, isFalse);
    expect(Target.supportedFor(app), [Target.otherDevice]);
  });

  test('not picking a connection method is the finished state', () async {
    await applyTrainerAppSelection(Kinomap());
    expect(core.logic.hasNoConnectionMethod, isFalse);
  });

  test('links its smarttrainerapps.com entry', () {
    expect(smartTrainerAppsUrl(Kinomap())?.path, '/apps/kinomap/');
  });
}
