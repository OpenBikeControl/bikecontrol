import 'dart:async';
import 'dart:io';

import 'package:bike_control/bluetooth/ble.dart';
import 'package:bike_control/bluetooth/devices/trainer_connection.dart';
import 'package:bike_control/bluetooth/messages/notification.dart' show AlertNotification;
import 'package:bike_control/bluetooth/peripheral_advertising_recovery.dart';
import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/apps/cycplus_bc2_ble_tile.dart';
import 'package:bike_control/widgets/title.dart' show packageInfoValue;
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// Presents BikeControl as a CYCPLUS BC2 shifter, for trainer apps that take
/// buttons over Bluetooth only from one (MyWhoosh, paired as a steering device).
class CycplusBc2BluetoothEmulator extends TrainerConnection with PeripheralAdvertisingRecovery {
  final PeripheralServer _server;
  final _bc2 = CycplusBc2Emulator();
  bool _isServiceAdded = false;
  bool _isSubscribedToEvents = false;
  String? _currentDeviceId;

  static const actions = [
    InGameAction.shiftUp,
    InGameAction.shiftDown,
    InGameAction.steerLeft,
    InGameAction.steerRight,
  ];

  @override
  PeripheralServer get advertisingServer => _server;

  CycplusBc2BluetoothEmulator({@visibleForTesting PeripheralServer? server})
    : _server = server ?? PeripheralServer(role: _advertisingRole),
      super(
        title: () => AppLocalizations.current.connectUsingBluetooth,
        type: ConnectionMethodType.bluetooth,
        supportedActions: actions,
      );

  @override
  bool get advertisingWanted => isStarted.value;

  /// Starts the role. A start that fails is undone ([stopServer]): the role
  /// would otherwise stay registered, protected and "started" with nothing
  /// behind it.
  Future<void> startServer() async {
    try {
      await _startServer();
    } catch (e) {
      try {
        await stopServer();
      } catch (stopError, s) {
        recordError(stopError, s, context: 'BC2 BLE cleanup after a failed start');
      }
      rethrow;
    }
  }

  Future<void> _startServer() async {
    isStarted.value = true;

    _server.onConnectionChanged((deviceId, connected) {
      if (!connected && deviceId == _currentDeviceId) {
        if (isConnected.value) {
          core.connection.signalNotification(
            AlertNotification(LogLevel.LOGLEVEL_INFO, 'Disconnected from app: ${_appName()}'),
          );
        }
        isConnected.value = false;
        _currentDeviceId = null;
        _bc2.reset();
      }
    });

    _server.onAdvertisingStateChanged((state, error) async {
      if (PeripheralAdvertisingRecovery.bluetoothWentAway(state, error)) {
        unawaited(
          recoverAfterBluetoothRestart(
            stillWanted: () => isStarted.value,
            ensureServices: () async {
              if (!await _ownServiceHosted()) await _addServices();
            },
          ).catchError((Object e, StackTrace s) => recordError(e, s, context: 'BC2 Bluetooth restart')),
        );
        return;
      }
      if (state == PeripheralAdvertisingState.error) {
        if (await recoverIfAlreadyAdvertising(error)) return;
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'BC2 failed to advertise${error != null ? ': $error' : ''}'),
        );
      }
    });

    while (!(await _server.isReady) && core.settings.getBc2BleEnabled()) {
      await Future.delayed(const Duration(seconds: 1));
    }

    if (!_isServiceAdded) {
      await Future.delayed(const Duration(seconds: 1));
      // Stopped while waiting.
      if (!isStarted.value) return;

      if (!_isSubscribedToEvents) {
        _isSubscribedToEvents = true;
        _server.onSubscriptionChanged((deviceId, characteristicId, isSubscribed) {
          if (isSubscribed &&
              characteristicId.toLowerCase() == CycplusBc2Emulator.TX_CHARACTERISTIC_UUID.toLowerCase()) {
            unawaited(onSubscribed(deviceId));
          }
        });
        _server.setReadHandler(BleUuid.DEVICE_INFORMATION_CHARACTERISTIC_BATTERY_LEVEL, (
          deviceId,
          characteristicId,
          offset,
          value,
        ) {
          return PeripheralReadRequestResult(value: Uint8List.fromList([100]));
        });
      }

      // Protected: the Bluetooth trainer bridge shares this peripheral and
      // would otherwise wipe this service when it starts or stops. (Device
      // Information and Battery are protected by the server while any role
      // uses them.)
      SharedPeripheral.protectServices(const [CycplusBc2Emulator.SERVICE_UUID]);
      await _addServices();
    }

    await restartAdvertising();
  }

  /// Registers this role's GATT services. Also run again when they went
  /// missing: a Bluetooth restart drops the whole GATT server, and only the
  /// trainer bridge would come back otherwise — advertising our UUID with no
  /// service behind it.
  Future<void> _addServices() async {
    if (!Platform.isWindows) {
      await _server.addService(
        BlePeripheralService(
          uuid: '180A',
          characteristics: [
            _immutableChar('2A29', 'BikeControl'),
            _immutableChar('2A26', packageInfoValue?.version ?? '1.0.0'),
          ],
        ),
      );
    }
    await _server.addService(
      BlePeripheralService(
        uuid: '180F',
        characteristics: [
          BlePeripheralCharacteristic(
            uuid: '2A19',
            properties: [CharacteristicProperty.read, CharacteristicProperty.notify],
            permissions: [PeripheralAttributePermission.readable],
          ),
        ],
      ),
    );

    await _server.addService(
      BlePeripheralService(
        uuid: CycplusBc2Emulator.SERVICE_UUID,
        characteristics: [
          BlePeripheralCharacteristic(
            uuid: CycplusBc2Emulator.TX_CHARACTERISTIC_UUID,
            properties: [CharacteristicProperty.notify],
            permissions: [],
          ),
          BlePeripheralCharacteristic(
            uuid: CycplusBc2Emulator.RX_CHARACTERISTIC_UUID,
            properties: [CharacteristicProperty.writeWithoutResponse, CharacteristicProperty.write],
            permissions: [PeripheralAttributePermission.writeable],
          ),
        ],
      ),
    );
    _isServiceAdded = true;
  }

  Future<bool> _ownServiceHosted() async {
    final hosted = (await _server.getServices()).map(SharedPeripheral.normalize).toSet();
    return hosted.contains(SharedPeripheral.normalize(CycplusBc2Emulator.SERVICE_UUID));
  }

  /// Registers our services again if they went missing (a Bluetooth restart)
  /// — asked by the trainer bridge before it advertises our UUID.
  Future<void> _ensureServicesHosted() async {
    if (!isStarted.value || !_isServiceAdded || await _ownServiceHosted()) return;
    if (isStarted.value) await _addServices();
  }

  /// This role's key in [SharedPeripheral]'s one advertisement.
  static const _advertisingRole = 'cycplus-bc2';

  @override
  Future<void> startServiceAdvertising() async {
    // A stopped role never advertises again — not even from a re-advertise
    // another role asked for while it was stopping.
    if (!isStarted.value) return;
    if (_isServiceAdded && !await _ownServiceHosted()) await _addServices();
    if (!isStarted.value) return;
    const own = [CycplusBc2Emulator.SERVICE_UUID];
    // The phone has one advertisement: keep the trainer bridge's services in
    // it, or MyWhoosh finds only the shifter and no trainer.
    SharedPeripheral.setAdvertisedServices(
      _advertisingRole,
      own,
      readvertise: restartAdvertising,
      ensureServices: _ensureServicesHosted,
    );
    final services = SharedPeripheral.fitPacket(
      // Windows: only UUIDs with a hosted service (another role may be mid-stop).
      await SharedPeripheral.hostedOnWindows(SharedPeripheral.advertisedServices(_advertisingRole, own)),
      inScanResponse: true,
    );
    if (!isStarted.value) return;
    await _server.startAdvertising(
      services: services,
      // Beside the trainer bridge this only adds our service: the bridge's
      // "<trainer> - BikeControl" name stays.
      // Windows rejects any local name in an advertisement (as the trainer
      // bridge already handles); there the service UUIDs alone identify us.
      localName: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? null
          : SharedPeripheral.advertisedLocalName(_advertisingRole, 'BikeControl'),
      // The 128-bit service UUID plus the name overflows the 31-byte primary
      // advertisement on Android.
      servicesInScanResponse: true,
    );
  }

  Future<void> stopServer() async {
    // First, before any await: nothing may bring this role back from here on
    // (a re-advertise in flight, a recovery, another role's hand-back).
    isStarted.value = false;
    isConnected.value = false;
    _currentDeviceId = null;
    // Out of the shared advertisement before its service goes: on Windows an
    // advertised UUID without a hosted service fails the whole advertisement.
    SharedPeripheral.removeAdvertisedServices(_advertisingRole);
    SharedPeripheral.unprotectServices(const [CycplusBc2Emulator.SERVICE_UUID]);
    // No more events or requests for a stopped role.
    await _server.dispose();
    _isSubscribedToEvents = false;
    await _server.stopAdvertising();
    for (final service in _ownServiceUuids) {
      await _server.removeService(service);
    }
    _isServiceAdded = false;
    // That ended the one shared advertisement: the trainer bridge, if still
    // serving, advertises again on its own.
    await SharedPeripheral.readvertiseOthers(_advertisingRole);
  }

  List<String> get _ownServiceUuids => [
    if (!Platform.isWindows) '180A',
    '180F',
    CycplusBc2Emulator.SERVICE_UUID,
  ];

  /// The trainer app subscribed to the lever notifications: it's connected.
  @visibleForTesting
  Future<void> onSubscribed(String deviceId) async {
    _currentDeviceId = deviceId;
    isConnected.value = true;
    core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_INFO, 'Connected to app: ${_appName()}'));
    await _notify(_bc2.connectFrame());
  }

  String _appName() => core.settings.getTrainerApp()?.name ?? 'app';

  Future<void> _notify(Uint8List frame) => _server.notify(
    characteristicId: CycplusBc2Emulator.TX_CHARACTERISTIC_UUID,
    value: frame,
    deviceId: _currentDeviceId,
  );

  BlePeripheralCharacteristic _immutableChar(String uuid, String value) => BlePeripheralCharacteristic(
    uuid: uuid,
    properties: [CharacteristicProperty.read],
    permissions: [PeripheralAttributePermission.readable],
    value: Uint8List.fromList(value.codeUnits),
  );

  /// Shifting is a short lever press, steering (the path at a junction) a
  /// long one.
  @override
  Future<ActionResult> sendAction(KeyPair keyPair, {required bool isKeyDown, required bool isKeyUp}) async {
    final button = keyPair.buttons.firstOrNull;
    final action = keyPair.inGameAction;
    if (_currentDeviceId == null) {
      return Error('No central connected', button: button);
    }
    final (lever, long) = switch (action) {
      InGameAction.shiftUp => (Bc2Lever.plus, false),
      InGameAction.shiftDown => (Bc2Lever.minus, false),
      InGameAction.steerRight => (Bc2Lever.plus, true),
      InGameAction.steerLeft => (Bc2Lever.minus, true),
      _ => (null, false),
    };
    if (action == null || lever == null) {
      return NotHandled('App does not support action: ${action?.title ?? keyPair.label}', button: button);
    }
    if (isKeyDown) await _notify(_bc2.press(lever, long: long));
    if (isKeyDown && isKeyUp) await Future.delayed(const Duration(milliseconds: 50));
    // A release without a press would read as one, and shift.
    if (isKeyUp && _bc2.isPressed(lever)) await _notify(_bc2.release(lever));
    return Success('Buttons ${action.title} sent', button: button);
  }

  @override
  Widget getTile({bool small = false}) => CycplusBc2BluetoothTile(small: small);
}
