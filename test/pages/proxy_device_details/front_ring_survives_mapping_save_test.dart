// Saving a button mapping re-applies the rider's shifting settings to every
// connected trainer. That must not move the virtual front derailleur: a rider
// on the big ring who edits a mapping mid-ride stays on the big ring, in the
// same rear gear.
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/transports/trainer_transport.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

class _SilentTransport implements TrainerTransport {
  @override
  String get id => 'silent';
  @override
  void Function()? onDisconnected;
  @override
  Future<void> connect() async {}
  @override
  Future<List<BleService>> discoverServices() async => const [];
  @override
  Future<Uint8List> read(String service, String characteristic) async => Uint8List(0);
  @override
  Future<void> write(String s, String c, Uint8List b, {bool withoutResponse = false}) async {}
  @override
  Future<void> subscribe(String s, String c, {required bool indicate}) async {}
  @override
  Stream<({String characteristic, Uint8List value})> get notifications => const Stream.empty();
  @override
  Future<void> disconnect() async {}
}

Future<void> main() async {
  await AppLocalizations.load(const Locale('en'));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    ProxyDevice.debugClearRememberedGears();
  });

  Future<(ProxyDevice, FitnessBikeDefinition)> connectedTrainerWithFrontShift() async {
    final device = ProxyDevice(
      BleDevice(
        deviceId: 'KICKR CORE 5775',
        name: 'KICKR CORE 5775',
        services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
      ),
    )..services = [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])];
    await core.shiftingConfigs.upsert(
      core.shiftingConfigs
          .activeFor(device.trainerKey)
          .copyWith(frontShiftEnabled: true, smallChainringTeeth: 34, largeChainringTeeth: 50, isActive: true),
    );
    final def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: device.services!,
      data: ValueNotifier(''),
      transport: _SilentTransport(),
    );
    addTearDown(def.dispose);
    device.debugAttachFitnessBike(def);
    device.applyTrainerSettings();
    core.connection.devices.add(device);
    addTearDown(() => core.connection.devices.remove(device));
    return (device, def);
  }

  test('saving a button mapping keeps the big ring and the rear gear', () async {
    final (_, def) = await connectedTrainerWithFrontShift();
    expect(def.frontShiftEnabled, isTrue);
    def.setTargetGear(def.currentGear.value + 3);
    await pumpEventQueue();
    expect(def.toggleFrontChainring(), isTrue);
    expect(def.frontRing.value, FrontRing.large);
    final gear = def.currentGear.value;

    await core.settings.setKeyMap(Zwift());

    expect(def.frontRing.value, FrontRing.large, reason: 'a mapping change must not shift to the small ring');
    expect(def.currentGear.value, gear);
  });

  test('re-applying the trainer settings keeps the big ring', () async {
    final (device, def) = await connectedTrainerWithFrontShift();
    def.toggleFrontChainring();

    device.applyTrainerSettings();

    expect(def.frontRing.value, FrontRing.large);
  });
}
