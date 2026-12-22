import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bike_control/bluetooth/ble.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/app_info_reassembler.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_steering_angle.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/trainer_connection.dart';
import 'package:bike_control/bluetooth/messages/notification.dart' show AlertNotification, LogNotification;
import 'package:bike_control/bluetooth/peripheral_advertising_recovery.dart';
import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart' show TrainerConnectionType;
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/apps/openbikecontrol_ble_tile.dart';
import 'package:bike_control/widgets/title.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' hide ButtonState;
import 'package:universal_ble/universal_ble.dart';

class OpenBikeControlBluetoothEmulator extends TrainerConnection
    with PeripheralAdvertisingRecovery
    implements SteeringAngleSink, LookAroundSink, BrakeSink, GearStateSink {
  final PeripheralServer _server;
  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier<AppInfo?>(null);
  bool _isServiceAdded = false;
  bool _isSubscribedToEvents = false;
  String? _currentDeviceId;
  final _appInfoReassembler = AppInfoReassembler();

  @override
  PeripheralServer get advertisingServer => _server;

  OpenBikeControlBluetoothEmulator({@visibleForTesting PeripheralServer? server})
    : _server = server ?? PeripheralServer(role: _advertisingRole),
      super(
        title: () => AppLocalizations.current.connectUsingBluetooth,
        type: ConnectionMethodType.openBikeControl,
        supportedActions: InGameAction.values,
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
        recordError(stopError, s, context: 'OpenBikeControl BLE cleanup after a failed start');
      }
      rethrow;
    }
  }

  Future<void> _startServer() async {
    isStarted.value = true;

    _server.onConnectionChanged((deviceId, connected) {
      print('Peripheral connection state: ${connected ? "connected" : "disconnected"} of $deviceId');
      if (connected) return;
      if (deviceId != _currentDeviceId) {
        // Another central (a second trainer app, a phone's own GATT client)
        // left: our app stays connected. Only a half-received app info with
        // no app behind it yet is dropped.
        if (_currentDeviceId == null) _appInfoReassembler.reset();
        return;
      }
      if (connectedApp.value != null) {
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_INFO, 'Disconnected from app: ${connectedApp.value?.appId}'),
        );
      }
      isConnected.value = false;
      connectedApp.value = null;
      _currentDeviceId = null;
      // Drop any half-received app-info so it can't poison the next central.
      _appInfoReassembler.reset();
    });

    _server.onAdvertisingStateChanged((state, error) async {
      if (kDebugMode) {
        print('OpenBikeControl advertising state: ${state.name}${error != null ? ' — $error' : ''}');
      }
      if (PeripheralAdvertisingRecovery.bluetoothWentAway(state, error)) {
        unawaited(
          recoverAfterBluetoothRestart(
            stillWanted: () => isStarted.value,
            ensureServices: () async {
              if (!await _ownServiceHosted()) await _addServices();
            },
          ).catchError((Object e, StackTrace s) => recordError(e, s, context: 'OpenBikeControl Bluetooth restart')),
        );
        return;
      }
      if (state == PeripheralAdvertisingState.error) {
        if (await recoverIfAlreadyAdvertising(error)) return;
        core.connection.signalNotification(
          AlertNotification(
            LogLevel.LOGLEVEL_WARNING,
            'OpenBikeControl failed to advertise${error != null ? ': $error' : ''}',
          ),
        );
      }
    });

    while (!(await _server.isReady) && core.settings.getObpBleEnabled()) {
      print('Waiting for peripheral manager to be ready...');
      await Future.delayed(Duration(seconds: 1));
    }

    if (!_isServiceAdded) {
      await Future.delayed(Duration(seconds: 1));
      // Stopped while waiting.
      if (!isStarted.value) return;

      // Protected: the Bluetooth trainer bridge shares this peripheral and
      // would otherwise wipe this service when it starts or stops — the
      // trainer app would lose the button characteristic. (Device Information
      // and Battery are protected by the server while any role uses them.)
      SharedPeripheral.protectServices(const [OpenBikeControlConstants.SERVICE_UUID]);

      if (!_isSubscribedToEvents) {
        _isSubscribedToEvents = true;

        _server.onSubscriptionChanged((deviceId, characteristicId, isSubscribed) {
          if (isSubscribed) _currentDeviceId = deviceId;
          print('Notify state changed for $characteristicId: $isSubscribed');
        });

        _server.setReadHandler(BleUuid.DEVICE_INFORMATION_CHARACTERISTIC_BATTERY_LEVEL, (
          deviceId,
          characteristicId,
          offset,
          value,
        ) {
          return PeripheralReadRequestResult(value: Uint8List.fromList([100]));
        });

        // Some apps (e.g. TrainingPeaks on macOS) split the app-info write
        // across several BLE packets; the reassembler accumulates fragments
        // until the flattened buffer parses. It's a field so disconnect can
        // reset it (see onConnectionChanged) and so it outlives this closure.
        _server.setWriteHandler(OpenBikeControlConstants.APPINFO_CHARACTERISTIC_UUID, (
          deviceId,
          characteristicId,
          offset,
          value,
        ) {
          if (value == null) return PeripheralWriteRequestResult();
          return onAppInfoWrite(deviceId, value);
        });

        // Played on this phone and on controllers that can vibrate.
        _server.setWriteHandler(OpenBikeControlConstants.HAPTIC_CHARACTERISTIC_UUID, (
          deviceId,
          characteristicId,
          offset,
          value,
        ) {
          if (value != null) unawaited(core.obcHaptics.handle(value));
          return PeripheralWriteRequestResult();
        });
      }

      await _addServices();
    }

    print('Starting advertising with OpenBikeControl service...');
    // Drop any stale/foreign advertisement (e.g. left over from a previous
    // session or another peripheral role) before claiming the shared manager.
    // stopAdvertising is idempotent on Darwin, so this is safe when idle.
    await restartAdvertising();
  }

  /// An App Information write from the central (possibly one fragment of it).
  @visibleForTesting
  PeripheralWriteRequestResult onAppInfoWrite(String deviceId, Uint8List value) {
    if (kDebugMode) {
      print('App info write from $deviceId: ${bytesToReadableHex(value)}');
    }
    final appInfo = _appInfoReassembler.offer(value);
    if (appInfo == null) {
      core.connection.signalNotification(
        LogNotification('Error parsing App Info ${bytesToHex(value)}: ${_appInfoReassembler.lastError}'),
      );
      return PeripheralWriteRequestResult();
    }
    isConnected.value = true;
    _currentDeviceId = deviceId;
    connectedApp.value = appInfo;
    supportedActions = appInfo.supportedButtons.mapNotNull((b) => b.action).toList();
    final trainerApp = core.settings.getTrainerApp();
    if (trainerApp != null) {
      unawaited(core.settings.setObpSupportedButtons(trainerApp.name, appInfo.supportedButtons));
    }
    core.connection.signalNotification(
      AlertNotification(LogLevel.LOGLEVEL_INFO, 'Connected to app: ${appInfo.appId}'),
    );
    core.connection.signalNotification(LogNotification('Parsed App Info: $appInfo'));
    return PeripheralWriteRequestResult();
  }

  /// Registers this role's GATT services. Also run again when they went
  /// missing: a Bluetooth restart drops the whole GATT server, and only the
  /// trainer bridge would come back otherwise — advertising our UUID with no
  /// service behind it.
  Future<void> _addServices() async {
    if (!Platform.isWindows) {
      // Device Information
      await _server.addService(
        BlePeripheralService(
          uuid: '180A',
          characteristics: [
            _immutableChar('2A29', 'BikeControl'),
            _immutableChar('2A25', '1337'),
            _immutableChar('2A27', '1.0'),
            _immutableChar('2A26', packageInfoValue?.version ?? '1.0.0'),
          ],
        ),
      );
    }
    // Battery Service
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

    // OpenBikeControl Service.
    await _server.addService(
      BlePeripheralService(
        uuid: OpenBikeControlConstants.SERVICE_UUID,
        characteristics: [
          BlePeripheralCharacteristic(
            uuid: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
            properties: [CharacteristicProperty.notify],
            permissions: [],
          ),
          BlePeripheralCharacteristic(
            uuid: OpenBikeControlConstants.HAPTIC_CHARACTERISTIC_UUID,
            properties: [CharacteristicProperty.writeWithoutResponse, CharacteristicProperty.write],
            permissions: [PeripheralAttributePermission.writeable],
          ),
          BlePeripheralCharacteristic(
            uuid: OpenBikeControlConstants.APPINFO_CHARACTERISTIC_UUID,
            properties: [CharacteristicProperty.writeWithoutResponse, CharacteristicProperty.write],
            permissions: [PeripheralAttributePermission.readable, PeripheralAttributePermission.writeable],
          ),
        ],
      ),
    );
    _isServiceAdded = true;
  }

  Future<bool> _ownServiceHosted() async {
    final hosted = (await _server.getServices()).map(SharedPeripheral.normalize).toSet();
    return hosted.contains(SharedPeripheral.normalize(OpenBikeControlConstants.SERVICE_UUID));
  }

  /// Registers our services again if they went missing (a Bluetooth restart)
  /// — asked by the trainer bridge before it advertises our UUID.
  Future<void> _ensureServicesHosted() async {
    if (!isStarted.value || !_isServiceAdded || await _ownServiceHosted()) return;
    if (isStarted.value) await _addServices();
  }

  /// This role's key in [SharedPeripheral]'s one advertisement.
  static const _advertisingRole = 'openbikecontrol';

  @override
  Future<void> startServiceAdvertising() async {
    // A stopped role never advertises again — not even from a re-advertise
    // another role asked for while it was stopping.
    if (!isStarted.value) return;
    if (_isServiceAdded && !await _ownServiceHosted()) await _addServices();
    if (!isStarted.value) return;
    const own = [OpenBikeControlConstants.SERVICE_UUID];
    // The phone has one advertisement: keep the trainer bridge's services in
    // it, or a trainer app taking both (Grimpa: buttons + trainer over
    // Bluetooth) finds only this controller and no trainer.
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
      // advertisement (Android "Data too large"); move the service UUIDs to the
      // scan response. Only affects Android; active scanners still see both.
      servicesInScanResponse: true,
    );
  }

  Future<void> stopServer() async {
    if (kDebugMode) {
      print('Stopping OpenBikeControl BLE server...');
    }
    // First, before any await: nothing may bring this role back from here on
    // (a re-advertise in flight, a recovery, another role's hand-back).
    isStarted.value = false;
    isConnected.value = false;
    connectedApp.value = null;
    _currentDeviceId = null;
    // Out of the shared advertisement before its service goes: on Windows an
    // advertised UUID without a hosted service fails the whole advertisement.
    SharedPeripheral.removeAdvertisedServices(_advertisingRole);
    SharedPeripheral.unprotectServices(const [OpenBikeControlConstants.SERVICE_UUID]);
    // No more events or requests for a stopped role.
    await _server.dispose();
    _isSubscribedToEvents = false;
    await _server.stopAdvertising();
    // Only our own services: the trainer bridge may be serving from the same
    // peripheral.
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
    OpenBikeControlConstants.SERVICE_UUID,
  ];

  BlePeripheralCharacteristic _immutableChar(String uuid, String value) => BlePeripheralCharacteristic(
    uuid: uuid,
    properties: [CharacteristicProperty.read],
    permissions: [PeripheralAttributePermission.readable],
    value: Uint8List.fromList(value.codeUnits),
  );

  @override
  Future<ActionResult> sendAction(KeyPair keyPair, {required bool isKeyDown, required bool isKeyUp}) async {
    final inGameAction = keyPair.inGameAction;

    final app = connectedApp.value;

    if (inGameAction == null) {
      return Error(
        'Invalid in-game action for key pair: ${keyPair.label}',
        button: keyPair.buttons.firstOrNull,
      );
    } else if (_currentDeviceId == null) {
      return Error(
        'No central connected',
        button: keyPair.buttons.firstOrNull,
      );
    } else if (app == null) {
      return Error(
        'No app info received from central',
        button: keyPair.buttons.firstOrNull,
      );
    }

    if (steersByAngleOnly(app, keyPair)) {
      return Success(
        '${inGameAction.title} sent as steering angle',
        button: keyPair.buttons.firstOrNull,
      );
    }

    if (inGameAction == InGameAction.lookAround) {
      return NotHandled(lookAroundNeedsAnalogInput, button: keyPair.buttons.firstOrNull);
    }

    final mappedButtons = app.supportedButtons.filter(
      (supportedButton) => supportedButton.action == inGameAction,
    );

    if (mappedButtons.isEmpty) {
      return NotHandled(
        'App does not support all buttons for action: ${inGameAction.title}',
        button: keyPair.buttons.firstOrNull,
      );
    }

    if (isKeyDown && isKeyUp) {
      final responseDataDown = OpenBikeProtocolParser.encodeButtonState(
        mappedButtons
            .map((b) => ButtonState(b, OpenBikeProtocolParser.pressedState(b, keyPair.inGameActionValue)))
            .toList(),
      );
      await _server.notify(
        characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
        value: responseDataDown,
        deviceId: _currentDeviceId,
      );
      final responseDataUp = OpenBikeProtocolParser.encodeButtonState(
        mappedButtons.map((b) => ButtonState(b, 0)).toList(),
      );
      await _server.notify(
        characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
        value: responseDataUp,
        deviceId: _currentDeviceId,
      );
    } else {
      final responseData = OpenBikeProtocolParser.encodeButtonState(
        mappedButtons
            .map(
              (b) => ButtonState(b, isKeyDown ? OpenBikeProtocolParser.pressedState(b, keyPair.inGameActionValue) : 0),
            )
            .toList(),
      );
      await _server.notify(
        characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
        value: responseData,
        deviceId: _currentDeviceId,
      );
    }

    return Success(
      'Buttons ${inGameAction.title} sent',
      button: keyPair.buttons.firstOrNull,
    );
  }

  @override
  bool get canSendSteeringAngle => _currentDeviceId != null && connectedApp.value != null;

  @override
  Future<void> sendSteeringAngle(int value) => _server.notify(
    characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
    value: OpenBikeProtocolParser.encodeSteeringAngleState(value),
    deviceId: _currentDeviceId,
  );

  @override
  bool get canSendLookAround => canSendSteeringAngle;

  @override
  Future<void> sendLookAround(int value) => _server.notify(
    characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
    value: OpenBikeProtocolParser.encodeLookAroundState(value),
    deviceId: _currentDeviceId,
  );

  @override
  bool get canSendBrake => canSendSteeringAngle;

  @override
  Future<void> sendBrake(int value) => _server.notify(
    characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
    value: OpenBikeProtocolParser.encodeBrakeState(value),
    deviceId: _currentDeviceId,
  );

  @override
  bool get canSendGearState => canSendSteeringAngle;

  @override
  Future<void> sendGearState(Uint8List message) => _server.notify(
    characteristicId: OpenBikeControlConstants.BUTTON_STATE_CHARACTERISTIC_UUID,
    value: message,
    deviceId: _currentDeviceId,
  );

  @override
  TrainerConnectionType? get virtualShiftingTransport => TrainerConnectionType.bluetooth;

  @override
  Widget getTile({bool small = false}) => OpenBikeControlBluetoothTile(small: small);
}
