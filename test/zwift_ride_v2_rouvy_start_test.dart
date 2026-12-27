import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show FtmsMdnsConstants, propPrefs;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// Records every BLE write.
class _RecordingBlePlatform extends FakeUniversalBlePlatform {
  final List<Uint8List> writes = [];

  @override
  Future<void> writeValue(
    String deviceId,
    String service,
    String characteristic,
    Uint8List value,
    BleOutputProperty bleOutputProperty,
  ) async {
    if (characteristic.toUpperCase() == FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID) {
      writes.add(value);
    }
  }
}

final _challenge = Uint8List.fromList([0xFF, 0x03, 0x00, 0x0A, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16]);

T _wire<T extends ZwiftUnlock>(T device) {
  final syncRx = BleCharacteristic(ZwiftConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID.toLowerCase(), [], []);
  device.customService = BleService(ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID.toLowerCase(), [syncRx]);
  device.syncRxCharacteristic = syncRx;
  device.isConnected = true;
  return device;
}

/// A Zwift Ride V2 that was never unlocked (no stored unlock), connected.
ZwiftRide _lockedRideV2() =>
    _wire(ZwiftRide(BleDevice(deviceId: 'ride-v2', name: 'Zwift Ride'))..firmwareVersion = '1.4.2');

/// A locked controller only sends its unlock challenge once it is started
/// (RideOn). Rouvy unlocks it through BikeControl's controller endpoint, which
/// answers Rouvy's RideOn itself, so the physical controller is started by
/// nobody unless BikeControl does it: a never-unlocked Ride V2 then stays
/// silent, no challenge reaches Rouvy and no press ever comes through
/// (support chat 568334e7).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingBlePlatform ble;

  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
    // The handshake looks for a custom device script on disk; there is none.
    final dir = Directory.systemTemp.createTempSync('ride_v2_rouvy_start');
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => dir.path,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(core.settings.prefs);
    core.actionHandler = StubActions();
    ble = _RecordingBlePlatform();
    UniversalBle.setInstance(ble);
    core.rouvyMdnsEmulator.clickEmulator.clearChallenge();
  });

  bool startedWithRideOn() => ble.writes.any((w) => listEquals(w, ZwiftConstants.RIDE_ON));

  group('with Rouvy selected', () {
    setUp(() => core.settings.setTrainerApp(Rouvy()));

    test('a locked Ride V2 is started on connect, so it sends its challenge', () async {
      final ride = _lockedRideV2();
      expect(ride.isPersistedUnlocked, isFalse);

      await ride.setupHandshake();

      expect(startedWithRideOn(), isTrue);
    });

    test('its challenge then reaches the Rouvy endpoint', () async {
      final ride = _lockedRideV2();
      await ride.setupHandshake();

      await ride.processCharacteristic(FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID, _challenge);

      expect(core.rouvyMdnsEmulator.clickEmulator.pendingChallenge, _challenge);
    });

    test('the legacy unified Click V2 is started too', () async {
      final click = _wire(ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click')));

      await click.setupHandshake();

      expect(startedWithRideOn(), isTrue);
    });

    test('a Ride V1 is started as always', () async {
      final ride = _wire(ZwiftRide(BleDevice(deviceId: 'ride-v1', name: 'Zwift Ride'))..firmwareVersion = '1.2.0');

      await ride.setupHandshake();

      expect(startedWithRideOn(), isTrue);
    });
  });

  test('switching to Rouvy reuses the Ride session started for status', () async {
    core.settings.setTrainerApp(MyWhoosh());
    final ride = _lockedRideV2();
    await ride.setupHandshake();
    expect(startedWithRideOn(), isTrue);
    ble.writes.clear();

    core.settings.setTrainerApp(Rouvy());
    ride.onTrainerAppChanged();
    await Future<void>.delayed(Duration.zero);

    expect(startedWithRideOn(), isFalse);
  });

  test('switching to Rouvy does not start it a second time', () async {
    core.settings.setTrainerApp(Rouvy());
    final ride = _lockedRideV2();
    await ride.setupHandshake();
    ble.writes.clear();

    core.settings.setTrainerApp(MyWhoosh());
    ride.onTrainerAppChanged();
    core.settings.setTrainerApp(Rouvy());
    ride.onTrainerAppChanged();
    await Future<void>.delayed(Duration.zero);

    expect(startedWithRideOn(), isFalse);
  });

  group('other trainer apps', () {
    test('switching away from Zwift starts an idle controller for status', () async {
      core.settings.setTrainerApp(Zwift());
      final ride = _lockedRideV2();
      await ride.setupHandshake();
      expect(startedWithRideOn(), isFalse);

      core.settings.setTrainerApp(MyWhoosh());
      ride.onTrainerAppChanged();
      await Future<void>.delayed(Duration.zero);
      expect(startedWithRideOn(), isTrue);
    });

    test('Zwift starts a locked Ride V2 itself through the bridge', () async {
      core.settings.setTrainerApp(Zwift());
      final ride = _lockedRideV2();

      await ride.setupHandshake();

      expect(startedWithRideOn(), isFalse);
    });

    test('another app starts a fresh Ride to obtain its status', () async {
      core.settings.setTrainerApp(MyWhoosh());
      final ride = _lockedRideV2();

      await ride.setupHandshake();

      expect(startedWithRideOn(), isTrue);
    });
  });
}
