// Support log (Android, KICKR CORE over Bluetooth): mid-ride every notification
// from the trainer stopped at once, with no disconnect. BikeControl kept the
// dead connection for 3.5 minutes and kept handing the trainer app the last
// power it had seen. A trainer that goes silent while the rider is pedalling
// has to be treated like one that dropped.
import 'dart:async';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart' show LogLevel, RetrofitMode;
import 'package:prop/transports/trainer_transport.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

class _Transport extends TrainerTransport {
  @override
  String get id => 'kickr';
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

/// Records the teardown instead of running the emulator machinery, which is
/// not what is under test.
class _Trainer extends ProxyDevice {
  _Trainer(super.scanResult);

  int teardowns = 0;
  int probes = 0;
  bool teardownFails = false;
  Future<Uint8List> Function() onProbe = () async => Uint8List.fromList([1]);

  @override
  Future<Uint8List> readUpstream(String serviceUuid, String characteristicUuid) {
    probes++;
    return onProbe();
  }

  @override
  Future<void> disconnect() async {
    teardowns++;
    isConnected = false;
    debugAttachFitnessBike(null);
    if (teardownFails) throw TimeoutException('disconnect');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Trainer trainer;
  late FitnessBikeDefinition def;
  late List<BaseNotification> notifications;
  late StreamSubscription<BaseNotification> sub;

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    core.connection.devices.clear();
    UniversalBle.setInstance(FakeUniversalBlePlatform());
    // Already scanning, so the rescan after a drop starts nothing here.
    core.connection.isScanning.value = true;
    notifications = [];
    sub = core.connection.actionStream.listen(notifications.add);
  });

  tearDown(() async {
    await sub.cancel();
    core.connection.devices.clear();
    await core.connection.stop();
  });

  void connect() {
    trainer = _Trainer(BleDevice(deviceId: 'kickr', name: 'KICKR CORE 1234'))
      ..services = [
        BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [
          BleCharacteristic(FitnessBikeDefinition.FITNESS_MACHINE_FEATURE_UUID, [CharacteristicProperty.read], []),
          BleCharacteristic(FitnessBikeDefinition.INDOOR_BIKE_DATA_UUID, [CharacteristicProperty.notify], []),
        ]),
      ]
      ..setRetrofitMode(RetrofitMode.bluetooth);
    def = FitnessBikeDefinition(
      connectedDevice: trainer.scanResult,
      connectedDeviceServices: trainer.services!,
      data: ValueNotifier<String>(''),
      transport: _Transport(),
    );
    trainer.emulator.debugSetActiveDefinition(def);
    trainer.debugAttachFitnessBike(def);
    trainer.isConnected = true;
    core.connection.devices.add(trainer);
  }

  /// Runs [body] on a fake clock with a connected trainer.
  void ride(void Function(FakeAsync async) body) => fakeAsync((async) {
    connect();
    body(async);
    def.dispose();
    async.flushMicrotasks();
  });

  /// One FTMS Indoor Bike Data frame: speed, cadence, power.
  Future<void> frame({int power = 298, int cadence = 85}) => trainer.processCharacteristic(
    FitnessBikeDefinition.INDOOR_BIKE_DATA_UUID,
    Uint8List.fromList([0x44, 0, 0xB8, 0x0B, (cadence * 2) & 0xFF, (cadence * 2) >> 8, power & 0xFF, power >> 8]),
  );

  void stream(FakeAsync async, int seconds, {int power = 298, int cadence = 85}) {
    for (var i = 0; i < seconds; i++) {
      frame(power: power, cadence: cadence);
      async.elapse(const Duration(seconds: 1));
    }
  }

  test('a trainer that goes silent while the rider is pedalling is dropped, once', () {
    ride((async) {
      stream(async, 15);
      async.elapse(const Duration(seconds: 15));
      expect(trainer.teardowns, 0, reason: 'a short gap is a slow link, not a dead one');

      async.elapse(const Duration(seconds: 15));
      expect(trainer.teardowns, 1);
      expect(trainer.isConnected, isFalse);
      expect(trainer.fitnessBike, isNull, reason: 'the trainer app stops getting the old power');
      expect(core.connection.devices, isNot(contains(trainer)), reason: 'rediscovery has to find it afresh');
      expect(
        notifications.whereType<AlertNotification>().where((n) => n.level == LogLevel.LOGLEVEL_WARNING),
        hasLength(1),
        reason: 'the rider is told, as for any other drop',
      );

      async.elapse(const Duration(minutes: 5));
      expect(trainer.teardowns, 1);
    });
  });

  test('a rider who stopped first is left alone', () {
    ride((async) {
      stream(async, 15);
      stream(async, 2, power: 0, cadence: 0);
      async.elapse(const Duration(minutes: 5));
      expect(trainer.teardowns, 0);
    });
  });

  test('slow but arriving frames are left alone', () {
    ride((async) {
      stream(async, 15);
      for (var i = 0; i < 10; i++) {
        async.elapse(const Duration(seconds: 12));
        frame();
      }
      expect(trainer.teardowns, 0);
    });
  });

  test('a trainer that never streamed is left alone', () {
    ride((async) {
      frame();
      async.elapse(const Duration(minutes: 5));
      expect(trainer.teardowns, 0);
    });
  });

  test('a trainer already disconnected is not dropped a second time', () {
    ride((async) {
      stream(async, 15);
      trainer.isConnected = false;
      async.elapse(const Duration(minutes: 5));
      expect(trainer.teardowns, 0);
    });
  });

  test('it is asked for a sign of life first, and an unanswered one does not hold up the reconnect', () {
    ride((async) {
      trainer.onProbe = () => Completer<Uint8List>().future;
      stream(async, 15);
      async.elapse(const Duration(seconds: 30));
      expect(trainer.probes, 1);
      expect(trainer.teardowns, 1);
    });
  });

  test('data coming back during that question cancels the reconnect', () {
    ride((async) {
      trainer.onProbe = () async {
        unawaited(frame());
        return Uint8List(0);
      };
      stream(async, 15);
      async.elapse(const Duration(seconds: 21));
      expect(trainer.probes, 1);
      expect(trainer.teardowns, 0);
    });
  });

  test('a teardown that fails still frees the trainer for rediscovery', () {
    ride((async) {
      trainer.teardownFails = true;
      stream(async, 15);
      async.elapse(const Duration(seconds: 30));
      expect(trainer.teardowns, 1);
      expect(core.connection.devices, isNot(contains(trainer)));
    });
  });
}
