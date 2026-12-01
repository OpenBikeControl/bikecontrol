import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/protocol/zp.pb.dart' hide TrainerMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// "Use the app's gears": the rider's shift presses go to Zwift, which runs its
/// own virtual shifting, and the bridge follows the ratio it sends.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await AppLocalizations.load(const Locale('en'));

  late ProxyDevice device;
  late FitnessBikeDefinition def;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    device = ProxyDevice(BleDevice(deviceId: 'x', name: 'Stages Bike 1234'));
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    device.emulator.debugSetActiveDefinition(def);
    device.debugWireFollowAppGears(def);
    // The controller keeps its configs across tests; start each one off.
    await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
  });

  Future<void> followAppGears(bool on) => core.shiftingConfigs.upsert(
    ShiftingConfig.defaults(trainerKey: device.trainerKey).copyWith(followAppGears: on),
  );

  group('ShiftingConfig.followAppGears', () {
    test('is off by default and round-trips through JSON', () {
      final cfg = ShiftingConfig.defaults(trainerKey: 'k');
      expect(cfg.followAppGears, isFalse);
      final on = cfg.copyWith(followAppGears: true);
      expect(ShiftingConfig.fromJson(on.toJson()).followAppGears, isTrue);
      expect(ShiftingConfig.fromJson(cfg.toJson()).followAppGears, isFalse);
      expect(on == cfg, isFalse);
    });
  });

  group('followsAppGears', () {
    test('needs the setting and Zwift', () async {
      core.settings.setTrainerApp(Zwift());
      expect(device.followsAppGears, isFalse, reason: 'off until the rider turns it on');

      await followAppGears(true);
      expect(device.followsAppGears, isTrue);

      core.settings.setTrainerApp(Rouvy());
      expect(device.followsAppGears, isFalse, reason: 'Rouvy shows BikeControl\'s gear instead');

      core.settings.setTrainerApp(MyWhoosh());
      expect(device.followsAppGears, isFalse, reason: 'MyWhoosh sends no gear ratio to follow');
    });
  });

  group('handleTrainerAction while following the app', () {
    test('a shift is handed on to the app and leaves the local gear alone', () async {
      core.settings.setTrainerApp(Zwift());
      await followAppGears(true);
      final gear = def.currentGear.value;

      final up = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp);
      final down = device.handleTrainerAction(ZwiftButtons.shiftUpLeft, InGameAction.shiftDown);

      expect(up, isA<NotHandled>(), reason: 'NotHandled sends the press on to the trainer app');
      expect(down, isA<NotHandled>());
      expect(def.currentGear.value, gear);
    });

    test('without the setting a shift stays local', () {
      core.settings.setTrainerApp(Zwift());
      final gear = def.currentGear.value;

      final up = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp);

      expect(up, isA<Ignored>());
      expect(def.currentGear.value, gear + 1);
    });

    test('ERG still steps the power target locally', () async {
      core.settings.setTrainerApp(Zwift());
      await followAppGears(true);
      def.setManualErgPower(150);

      final up = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp);

      expect(up, isA<Success>());
      expect(def.ergTargetPower.value, 155);
    });

    test('a front shift is unavailable — the app owns the drivetrain', () async {
      core.settings.setTrainerApp(Zwift());
      await core.shiftingConfigs.upsert(
        ShiftingConfig.defaults(
          trainerKey: device.trainerKey,
        ).copyWith(followAppGears: true, frontShiftEnabled: true),
      );
      def.setFrontShiftEnabled(true);

      final result = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.frontShift);

      expect(result, isA<Ignored>());
      expect(def.frontRing.value, FrontRing.small);
    });
  });

  group('leaving the app\'s gears', () {
    // The app's last ratio must not keep driving resistance once the rider
    // turns the setting off: the table gear the readout shows takes over.
    test('turning the setting off puts the table gear in effect at once', () async {
      core.settings.setTrainerApp(Zwift());
      await followAppGears(true);
      def.debugProcessZwiftSyncForTesting(<int>[
        Opcode.TRAINER_CONFIG_SET.value,
        ...TrainerConfigSet(bikeSim: TrainerBikeSim(simulatedVirtualGearRatio: 26700)).writeToBuffer(),
      ]);
      expect(def.zwiftGearRatioForTesting, 26700);

      await followAppGears(false);

      final table = (def.gearRatios.value[def.currentGear.value - 1] * 10000).round();
      expect(def.zwiftGearRatioForTesting, table);
    });
  });

  group('forwardsShiftsToApp', () {
    test('only shifts, only while following, never in ERG', () async {
      core.settings.setTrainerApp(Zwift());
      expect(device.forwardsShiftsToApp(InGameAction.shiftUp), isFalse, reason: 'setting off');

      await followAppGears(true);
      expect(device.forwardsShiftsToApp(InGameAction.shiftUp), isTrue);
      expect(device.forwardsShiftsToApp(InGameAction.shiftDown), isTrue);
      expect(device.forwardsShiftsToApp(InGameAction.frontShift), isFalse);
      expect(device.forwardsShiftsToApp(InGameAction.trainerSwitchMode), isFalse);

      def.setManualErgPower(150);
      expect(device.forwardsShiftsToApp(InGameAction.shiftUp), isFalse, reason: 'ERG steps watts locally');
    });
  });

  test('the bridge reports its own gear to Rouvy and Zwift, unless the rider rides Zwift\'s gears', () async {
    core.settings.setTrainerApp(Rouvy());
    expect(def.reportGearToApp!(), isTrue);

    // Turned on under Zwift and kept: Rouvy still gets BikeControl's gear.
    await followAppGears(true);
    expect(def.reportGearToApp!(), isTrue);
    expect(def.followAppGearRatio!(), isFalse);

    await followAppGears(false);
    core.settings.setTrainerApp(Zwift());
    expect(def.reportGearToApp!(), isTrue);
    expect(def.gearIndexPageUnwrapped!(), isTrue, reason: 'Zwift reads the gear page bare');

    await followAppGears(true);
    expect(def.reportGearToApp!(), isFalse, reason: "Zwift's readout is already right");
  });

  test('the definition follows the app ratio exactly when the rider follows the app', () async {
    core.settings.setTrainerApp(Zwift());
    await followAppGears(true);

    expect(def.followAppGearRatio!(), isTrue);

    core.settings.setTrainerApp(MyWhoosh());
    expect(def.followAppGearRatio!(), isFalse);
  });
}
