import 'dart:async';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/wifi_trainer_scanner.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nsd/nsd.dart';
import 'package:universal_ble/universal_ble.dart';

import 'harness/test_env.dart';

/// USB gamepads and Wi-Fi trainers need no Bluetooth, so a PC without an
/// adapter, or with Bluetooth off, must still list them.
void main() async {
  final env = await IntegrationEnv.setUp();
  core.connection.initialize();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void plugInGamepad({String id = 'pad-1', String name = 'Xbox Wireless Controller'}) {
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/gamepads'),
      (call) async => call.method == 'listGamepads'
          ? <dynamic>[
              {'id': id, 'name': name},
            ]
          : null,
    );
  }

  final kickr = Service(
    name: 'KICKR CORE 7E57',
    type: WifiTrainerScanner.serviceType,
    port: 36866,
    addresses: [InternetAddress('192.168.1.50')],
  );

  setUp(() async {
    await env.resetState();
    core.actionHandler = StubActions();
    plugInGamepad();
  });

  tearDown(() async {
    await env.resetConnection();
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/gamepads'),
      (call) async => call.method == 'listGamepads' ? <dynamic>[] : null,
    );
  });

  Future<void> waitForGamepadAndTrainer() async {
    await IntegrationEnv.waitFor(
      () => core.connection.gamepadDevices.isNotEmpty,
      description: 'the gamepad to be listed',
    );
    await IntegrationEnv.waitFor(
      () => core.connection.devices.whereType<ProxyDevice>().isNotEmpty,
      description: 'the Wi-Fi trainer to be listed',
    );
  }

  test('without Bluetooth, gamepads and Wi-Fi trainers are still listed', () async {
    env.ble.availability = AvailabilityState.unsupported;
    env.mdns.addForeignService(kickr);

    core.connection.startNonBluetoothDiscovery();

    await waitForGamepadAndTrainer();
    expect(core.connection.gamepadDevices.single, isA<GamepadDevice>());
    expect(env.ble.scanning, isFalse);
  });

  test('scanning on a PC without a Bluetooth adapter skips the BLE scan and still lists the rest', () async {
    env.ble.availability = AvailabilityState.unsupported;
    // What the Windows plugin does when there is no radio.
    env.ble.startScanError = PlatformException(code: 'NoAdapter', message: 'No Bluetooth adapter');
    env.mdns.addForeignService(kickr);

    await core.connection.performScanning();

    await waitForGamepadAndTrainer();
    expect(env.ble.startScanCalls, 0);
  });

  test('an adapter that shows up after a skipped Bluetooth scan gets scanned', () async {
    env.ble.availability = AvailabilityState.unsupported;
    await core.connection.performScanning();
    expect(env.ble.startScanCalls, 0);
    expect(core.connection.isScanning.value, isTrue, reason: 'gamepads and Wi-Fi trainers are still being looked for');

    // A USB dongle plugged in, or Windows reporting the radio late.
    env.ble.availability = AvailabilityState.poweredOn;
    await core.connection.performScanning();

    expect(env.ble.startScanCalls, 1);
  });

  test('a Bluetooth scan that fails to start does not stop gamepad and Wi-Fi discovery', () async {
    env.ble.startScanError = PlatformException(code: 'NoAdapter', message: 'No Bluetooth adapter');
    env.mdns.addForeignService(kickr);

    await core.connection.performScanning();

    await waitForGamepadAndTrainer();
  });

  group('a Bluetooth scan that fails to start', () {
    setUp(() => core.connection.bleScanStartRetryDelay = const Duration(milliseconds: 20));

    // Windows reports the radio as powered on a moment before it can scan:
    // after Bluetooth off/on, StartScan threw "Das Gerät kann nicht verwendet
    // werden", nothing retried, and no controller or trainer came back.
    test('is retried until the scan runs', () async {
      env.ble.startScanError = PlatformException(code: 'failed', message: 'Das Gerät kann nicht verwendet werden.');

      await core.connection.performScanning();
      expect(env.ble.startScanCalls, 1);
      expect(core.connection.isScanning.value, isTrue);

      env.ble.startScanError = null;
      await IntegrationEnv.waitFor(() => env.ble.scanning, description: 'the BLE scan to start on a retry');
      expect(env.ble.startScanCalls, greaterThanOrEqualTo(2));
      expect(core.connection.describeBleScan(), startsWith('running since'));
    });

    test('is not retried once scanning was stopped', () async {
      env.ble.startScanError = PlatformException(code: 'failed', message: 'not ready');

      await core.connection.performScanning();
      await core.connection.stop();
      env.ble.startScanError = null;
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(env.ble.startScanCalls, 1);
      expect(env.ble.scanning, isFalse);
    });

    test('gives up after a few tries and says so in the support bundle', () async {
      env.ble.startScanError = PlatformException(code: 'failed', message: 'not ready');

      await core.connection.performScanning();
      await Future<void>.delayed(const Duration(seconds: 2));

      // The first try and five retries (20+40+80+160+320 ms), then no more.
      expect(env.ble.startScanCalls, 6);
      final calls = env.ble.startScanCalls;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(env.ble.startScanCalls, calls, reason: 'retries are bounded');
      expect(core.connection.describeBleScan(), contains('start failed'));
    });

    test('starts again when Bluetooth reports it is on', () async {
      core.connection.bleScanStartRetryDelay = const Duration(minutes: 5);
      env.ble.startScanError = PlatformException(code: 'failed', message: 'not ready');
      await core.connection.performScanning();

      // Past onboarding, so Bluetooth coming on starts the scan.
      await core.settings.setOnboardingState(Settings.onboardingStateCompleted);
      env.ble.startScanError = null;
      env.ble.updateAvailability(AvailabilityState.poweredOn);

      await IntegrationEnv.waitFor(() => env.ble.scanning, description: 'the BLE scan to start once Bluetooth is on');
      expect(env.ble.startScanCalls, 2);
    });

    test('a start already under way is not started a second time', () async {
      env.ble.startScanError = PlatformException(code: 'failed', message: 'not ready');
      await core.connection.performScanning();

      // The retry's start is pending (the platform is slow to answer)...
      final gate = Completer<void>();
      env.ble.startScanGate = gate;
      env.ble.startScanError = PlatformException(code: 'failed', message: 'already scanning');
      await IntegrationEnv.waitFor(() => env.ble.startScanCalls == 2, description: 'the retry to start the scan');
      // ...when Bluetooth reports it is on, which asks for a scan as well.
      unawaited(core.connection.performScanning());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(env.ble.startScanCalls, 2);

      env.ble.startScanError = null;
      gate.complete();
      await IntegrationEnv.waitFor(() => env.ble.scanning, description: 'the pending start to finish');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(env.ble.startScanCalls, 2, reason: 'no extra retries were scheduled');
    });

    test('stopping while a retry is starting the scan leaves it stopped', () async {
      // Android restarts a running scan periodically: nothing may arm that
      // for a scan that was stopped.
      debugHostPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugHostPlatformOverride = null);
      core.connection.bleScanRestartInterval = const Duration(milliseconds: 50);
      env.ble.startScanError = PlatformException(code: 'failed', message: 'not ready');
      await core.connection.performScanning();

      final gate = Completer<void>();
      env.ble.startScanGate = gate;
      env.ble.startScanError = null;
      await IntegrationEnv.waitFor(() => env.ble.startScanCalls == 2, description: 'the retry to start the scan');

      // stop() drops the scan generation before its first await; the
      // platform's command queue holds its own calls behind the pending start.
      final stopping = core.connection.stop();
      gate.complete();
      await stopping;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(env.ble.scanning, isFalse, reason: 'no native scan that nothing tracks');
      expect(core.connection.describeBleScan(), 'not running');
      final starts = env.ble.startScanCalls;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(env.ble.startScanCalls, starts, reason: 'no periodic restart armed behind stop()');
    });
  });

  test('turning Bluetooth off keeps looking for gamepads', () async {
    await core.connection.performScanning();
    await IntegrationEnv.waitFor(
      () => core.connection.gamepadDevices.isNotEmpty,
      description: 'the gamepad to be listed',
    );

    env.ble.availability = AvailabilityState.poweredOff;
    env.ble.updateAvailability(AvailabilityState.poweredOff);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // A pad plugged in after Bluetooth went off still shows up.
    plugInGamepad(id: 'pad-2', name: '8BitDo Pro 2');
    await IntegrationEnv.waitFor(
      () => core.connection.gamepadDevices.any((pad) => pad.id == 'pad-2'),
      description: 'the new gamepad to be listed',
    );
  });
}
