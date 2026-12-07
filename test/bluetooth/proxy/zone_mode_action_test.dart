import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// The "Zone mode" button, and what the shift and SIM / ERG buttons do while
/// Zone mode holds a limit.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await AppLocalizations.load(const Locale('en'));
  // Pro checks reach Supabase.instance: an offline dummy one.
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'zone-mode-action-test-anon-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  late ProxyDevice device;
  late FitnessBikeDefinition def;
  final button = ZwiftButtons.shiftDownLeft;
  ActionResult press(InGameAction action) => device.handleTrainerAction(button, action);

  setUp(() async {
    IAPManager.instance.setProForTesting(enabled: true);
    core.actionHandler = StubActions();
    device = ProxyDevice(BleDevice(deviceId: 'x', name: 'KICKR'));
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    device.emulator.debugSetActiveDefinition(def);
    await core.zoneMode.update(
      (_) => const ZoneModeConfig(floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 250),
    );
    core.zoneMode.status.value = const ZoneModeStatus.off();
    core.zoneMode.onRelease = null;
  });

  tearDown(() => IAPManager.instance.setProForTesting(enabled: false));

  test('the Zone mode button switches it on and off', () {
    expect(press(InGameAction.zoneMode).message, AppLocalizations.current.zoneActionOn);
    expect(core.zoneMode.config.enabled, isTrue);
    expect(press(InGameAction.zoneMode).message, AppLocalizations.current.zoneActionOff);
    expect(core.zoneMode.config.enabled, isFalse);
  });

  test('while Zone mode holds a limit the button hands back', () {
    var released = 0;
    core.zoneMode.onRelease = () => released++;
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    final result = press(InGameAction.zoneMode);
    expect(result, isA<Success>());
    expect(released, 1);
  });

  test('without Pro the button says so and changes nothing', () {
    IAPManager.instance.setProForTesting(enabled: false);
    final result = press(InGameAction.zoneMode);
    expect(result, isA<Ignored>());
    expect(result.message, AppLocalizations.current.zoneNeedsPro);
    expect(core.zoneMode.config.enabled, isFalse);
  });

  test('with no range to hold the button says what is missing', () async {
    await core.zoneMode.update((c) => c.copyWith(floorOn: false, ceilingOn: false));
    final result = press(InGameAction.zoneMode);
    expect(result.message, AppLocalizations.current.zoneNoRange);
    expect(core.zoneMode.config.enabled, isFalse);
  });

  test('shifting while Zone mode holds moves the gear, not its target', () {
    def.setTargetGear(10);
    def.setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    press(InGameAction.shiftUp);
    expect(def.ergTargetPower.value, 150);
    expect(def.trainerMode.value, TrainerMode.ergMode, reason: 'the trainer stays on the hold');
    expect(def.isManualErg, isTrue);
    expect(def.currentGear.value, 11);
    press(InGameAction.shiftDown);
    press(InGameAction.shiftDown);
    expect(def.trainerMode.value, TrainerMode.ergMode);
    expect(def.currentGear.value, 9);
  });

  test('the front shift while Zone mode holds moves the ring for later', () {
    def.setChainringTeeth(34, 50);
    def.setFrontShiftEnabled(true);
    def.setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    final result = press(InGameAction.frontShift);
    expect(result, isA<Success>());
    expect(def.frontRing.value, FrontRing.large);
    expect(def.trainerMode.value, TrainerMode.ergMode);
    expect(def.ergTargetPower.value, 150);
  });

  test('intensity up / down while Zone mode holds leave its target alone', () {
    def.setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    for (final action in [InGameAction.trainerIntensityUp, InGameAction.trainerIntensityDown]) {
      final result = press(action);
      expect(result, isA<Ignored>());
      expect(result.message, AppLocalizations.current.zoneHoldsTarget);
      expect(def.ergTargetPower.value, 150);
      expect(def.isManualErg, isTrue);
    }
  });

  test('an ERG target preset while Zone mode holds leaves its target alone', () {
    def.setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    final result = device.handleTrainerAction(button, InGameAction.ergSetTarget, value: 400);
    expect(result, isA<Ignored>());
    expect(result.message, AppLocalizations.current.zoneHoldsTarget);
    expect(def.ergTargetPower.value, 150);
  });

  test('SIM / ERG while Zone mode holds hands back', () {
    var released = 0;
    core.zoneMode.onRelease = () => released++;
    def.setManualErgPower(150);
    core.zoneMode.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 20),
    );
    final result = press(InGameAction.trainerSwitchMode);
    expect(result.message, AppLocalizations.current.zoneAlertBack);
    expect(released, 1);
  });
}
