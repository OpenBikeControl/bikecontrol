// A rider who starts Pro while the trainer app is already connected must not
// keep burning the daily virtual shifting trial: the budget used to be
// re-evaluated only when the trainer app's connection changed, so the session
// that began before the purchase kept counting and cut virtual shifting off
// at the daily limit despite an active Pro entitlement.
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart' show RetrofitMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'vs-budget-pro-mid-session-test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  late ProxyDevice trainer;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'trainer_app': 'MyWhoosh', 'retrofit_mode_KICKR CORE': 'wifi'});
    core.settings.prefs = await SharedPreferences.getInstance();
    final prefs = core.bridgeUsageTracker.prefs;
    await prefs.remove('bridge_usage_date');
    await prefs.remove('bridge_usage_seconds');
    core.actionHandler = StubActions();
    IAPManager.instance.setProForTesting(enabled: false);
    trainer = ProxyDevice(
      BleDevice(
        deviceId: 'y',
        name: 'KICKR CORE',
        services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
      ),
    );
    trainer.setRetrofitMode(RetrofitMode.wifi);
    addTearDown(() {
      trainer.emulator.isConnected.value = false;
      core.bridgeUsageTracker.stopSession();
      IAPManager.instance.setProForTesting(enabled: false);
    });
  });

  test('without Pro, a connected trainer app counts down the daily trial', () {
    trainer.emulator.isConnected.value = true;
    expect(core.bridgeUsageTracker.isCountingDown, isTrue);
  });

  test('Pro started while the trainer app stays connected stops the countdown', () {
    trainer.emulator.isConnected.value = true;
    expect(core.bridgeUsageTracker.isCountingDown, isTrue);

    IAPManager.instance.setProForTesting(enabled: true);

    expect(core.bridgeUsageTracker.isCountingDown, isFalse);
  });

  test('Pro on a trainer that is not bridging leaves the shared tracker alone', () {
    // Another trainer's bridge session owns the shared tracker; this one is
    // idle, so a Pro change must not touch it.
    core.bridgeUsageTracker.startSession();
    IAPManager.instance.setProForTesting(enabled: true);
    expect(core.bridgeUsageTracker.isCountingDown, isTrue);
  });
}
