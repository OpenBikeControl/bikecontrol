import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/transports/trainer_transport.dart';
import 'package:prop/utils/constants.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

class _Transport extends TrainerTransport {
  @override
  String get id => 'kickr-bike';
  @override
  Future<void> connect() async {}
  @override
  Future<List<BleService>> discoverServices() async => const [];
  @override
  Future<Uint8List> read(String service, String characteristic) async => Uint8List(0);
  @override
  Future<void> write(String service, String characteristic, Uint8List bytes, {bool withoutResponse = false}) async {}
  @override
  Future<void> subscribe(String service, String characteristic, {required bool indicate}) async {}
  @override
  Stream<({String characteristic, Uint8List value})> get notifications => const Stream.empty();
  @override
  Future<void> disconnect() async {}
}

List<BleService> kickrBikeServices() => [
  BleService(FtmsMdnsConstants.ZWIFT_PLAY_SERVICE_UUID, [
    BleCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, [CharacteristicProperty.notify], []),
    BleCharacteristic(FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID, [CharacteristicProperty.write], []),
    BleCharacteristic(FtmsMdnsConstants.ZWIFT_SYNC_TX_CHARACTERISTIC_UUID, [CharacteristicProperty.indicate], []),
  ]),
  BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [
    BleCharacteristic(FitnessBikeDefinition.FITNESS_MACHINE_CONTROL_POINT_UUID, [
      CharacteristicProperty.write,
      CharacteristicProperty.indicate,
    ], []),
  ]),
];

/// A KICKR BIKE shifts on its own paddles whatever BikeControl sends, and
/// pushes the gear it is in. BikeControl's gear would stack on top of it, so
/// riding the bike's gears is the default there.
Future<void> main() async {
  await AppLocalizations.load(const Locale('en'));

  late ProxyDevice device;
  late FitnessBikeDefinition def;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    device = ProxyDevice(BleDevice(deviceId: 'kickr-bike', name: 'KICKR BIKE SHIFT 7574'))
      ..services = kickrBikeServices();
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: device.services!,
      data: ValueNotifier<String>(''),
      transport: _Transport(),
    );
    device.emulator.debugSetActiveDefinition(def);
    device.debugAttachFitnessBike(def);
    def.subscribeToTrainer();
    await pumpEventQueue();
    def.onNotification(FtmsMdnsConstants.ZWIFT_SYNC_TX_CHARACTERISTIC_UUID, Uint8List.fromList(FtmsMdnsConstants.RIDE_ON));
    await pumpEventQueue();
  });

  tearDown(() {
    device.debugAttachFitnessBike(null);
    def.dispose();
  });

  void bikeShifts(int rear) =>
      def.onNotification(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, Uint8List.fromList([0x42, 0x32, 0x02, 0x20, rear]));

  test('the bike\'s gears are in effect by default once it shifts by itself', () async {
    await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
    device.debugWireGears(def);
    expect(device.usesTrainerGears, isFalse, reason: 'nothing says it shifts by itself yet');

    bikeShifts(8);

    expect(device.usesTrainerGears, isTrue);
    expect(device.trainerGearsSetting, isTrue, reason: 'the switch shows what is in effect');
    expect(def.trainerGearsInEffect.value, isTrue);
  });

  test('a rider who switched it off keeps BikeControl\'s gears', () async {
    await core.shiftingConfigs.upsert(
      ShiftingConfig.defaults(trainerKey: device.trainerKey).copyWith(useTrainerGears: false),
    );
    device.debugWireGears(def);
    bikeShifts(8);
    expect(device.usesTrainerGears, isFalse);
    expect(def.trainerGearsInEffect.value, isFalse);
  });

  test('a shift on BikeControl says the bike shifts by itself, not that the gear is at its end', () async {
    await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
    device.debugWireGears(def);
    bikeShifts(8);

    final up = device.handleTrainerAction(ControllerButton('x'), InGameAction.shiftUp);
    final down = device.handleTrainerAction(ControllerButton('x'), InGameAction.shiftDown);

    expect(up.message, AppLocalizations.current.trainerShiftsByItself);
    expect(down.message, AppLocalizations.current.trainerShiftsByItself);
  });

  group('ShiftingConfig.useTrainerGears', () {
    test('unset until the rider chooses, and only a choice is saved', () {
      final cfg = ShiftingConfig.defaults(trainerKey: 'k');
      expect(cfg.useTrainerGears, isNull);
      expect(ShiftingConfig.fromJson(cfg.toJson()).useTrainerGears, isNull);
      expect(ShiftingConfig.fromJson(cfg.copyWith(useTrainerGears: false).toJson()).useTrainerGears, isFalse);
      expect(ShiftingConfig.fromJson(cfg.copyWith(useTrainerGears: true).toJson()).useTrainerGears, isTrue);
    });

    test('8.0 wrote false for every rider: that is no choice, true still is', () {
      final json = ShiftingConfig.defaults(trainerKey: 'k').toJson();
      expect(ShiftingConfig.fromJson({...json, 'useTrainerGears': false}).useTrainerGears, isNull);
      expect(ShiftingConfig.fromJson({...json, 'useTrainerGears': true}).useTrainerGears, isTrue);
    });
  });
}
