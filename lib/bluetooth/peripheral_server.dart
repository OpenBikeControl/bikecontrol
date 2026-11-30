import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:prop/emulators/transporter/shared_peripheral.dart';
import 'package:universal_ble/universal_ble.dart';

/// Thin wrapper around [UniversalBlePeripheral]'s static API that lets
/// several PeripheralServer instances — and the trainer bridge — coexist
/// without clobbering each other's read/write handlers: universal_ble exposes
/// a single global read handler and write handler, so every role registers
/// with [SharedPeripheral]'s one router, which dispatches by characteristic
/// UUID.
class PeripheralServer {
  PeripheralServer({String? role}) : _role = role;

  final String? _role;

  /// This server's key for [SharedPeripheral]'s advertising-error routing:
  /// an advertising error reaches only the server that advertised last.
  late final String role = _role ?? 'peripheral-${identityHashCode(this)}';

  final Map<String, OnPeripheralReadRequest> _readHandlers = {};
  final Map<String, OnPeripheralWriteRequest> _writeHandlers = {};
  StreamSubscription<BlePeripheralConnectionStateChanged>? _connectionSub;
  StreamSubscription<BlePeripheralCharacteristicSubscriptionChanged>? _subscriptionSub;
  StreamSubscription<BlePeripheralAdvertisingStateChanged>? _advertisingSub;

  void onConnectionChanged(void Function(String deviceId, bool connected) callback) {
    _connectionSub?.cancel();
    _connectionSub = UniversalBlePeripheral.connectionStateStream.listen((e) {
      callback(e.deviceId, e.connected);
    });
  }

  void onSubscriptionChanged(void Function(String deviceId, String characteristicId, bool isSubscribed) callback) {
    _subscriptionSub?.cancel();
    _subscriptionSub = UniversalBlePeripheral.characteristicSubscriptionStream.listen((e) {
      callback(e.deviceId, e.characteristicId, e.isSubscribed);
    });
  }

  void onAdvertisingStateChanged(void Function(PeripheralAdvertisingState state, String? error) callback) {
    _advertisingSub?.cancel();
    // Only this server's advertising errors (and the reports every role
    // needs, like Bluetooth going away) — not another role's.
    _advertisingSub = SharedPeripheral.advertisingStateStream(role).listen((e) {
      callback(e.state, e.error);
    });
  }

  void setReadHandler(String characteristicId, OnPeripheralReadRequest handler) {
    final previous = _readHandlers[characteristicId.toLowerCase()];
    if (previous != null) SharedPeripheral.removeReadHandler(characteristicId, previous);
    _readHandlers[characteristicId.toLowerCase()] = handler;
    SharedPeripheral.setReadHandler(characteristicId, handler);
  }

  void setWriteHandler(String characteristicId, OnPeripheralWriteRequest handler) {
    final previous = _writeHandlers[characteristicId.toLowerCase()];
    if (previous != null) SharedPeripheral.removeWriteHandler(characteristicId, previous);
    _writeHandlers[characteristicId.toLowerCase()] = handler;
    SharedPeripheral.setWriteHandler(characteristicId, handler);
  }

  /// iOS serves its own Device Information (Apple, iPhone model) and Battery
  /// services to every central. Adding ours as well makes the phone list each
  /// twice, which trainer apps (Rouvy) trip over — so there the system's copy
  /// is the only one.
  static bool get systemHostsStandardServices =>
      debugSystemHostsStandardServices ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  @visibleForTesting
  static bool? debugSystemHostsStandardServices;

  static const _standardServices = {
    '0000180a-0000-1000-8000-00805f9b34fb', // Device Information
    '0000180f-0000-1000-8000-00805f9b34fb', // Battery
  };

  static bool _isStandard(String serviceId) => _standardServices.contains(SharedPeripheral.normalize(serviceId));

  static bool _hostedBySystem(String serviceId) => systemHostsStandardServices && _isStandard(serviceId);

  /// Device Information and Battery are shared with the other roles that add
  /// them (OpenBikeControl, BC2, the Zwift emulator): added once — Android
  /// rejects a second addService of the same UUID — protected from the trainer
  /// bridge while any role still needs them, and removed with the last.
  Future<void> addService(BlePeripheralService service) async {
    if (_hostedBySystem(service.uuid)) return;
    if (_isStandard(service.uuid)) return SharedPeripheral.addSharedService(this, service);
    await UniversalBlePeripheral.addService(service);
  }

  Future<void> removeService(String serviceId) async {
    if (_hostedBySystem(serviceId)) return;
    if (_isStandard(serviceId)) return SharedPeripheral.removeSharedService(this, serviceId);
    await UniversalBlePeripheral.removeService(serviceId);
  }

  Future<void> clearServices() => UniversalBlePeripheral.clearServices();

  Future<List<String>> getServices() => UniversalBlePeripheral.getServices();

  Future<void> startAdvertising({
    required List<String> services,
    String? localName,
    // Put service UUIDs in the Android scan response instead of the primary
    // advertisement. Needed when a 128-bit UUID + name would overflow the
    // 31-byte primary packet (e.g. the Rouvy Zwift emulator advertisement).
    bool servicesInScanResponse = false,
  }) {
    SharedPeripheral.willAdvertise(role);
    return UniversalBlePeripheral.startAdvertising(
      services: services,
      localName: localName,
      platformConfig: PeripheralPlatformConfig(
        android: PeripheralAndroidOptions(
          addManufacturerDataInScanResponse: true,
          addServicesInScanResponse: servicesInScanResponse,
        ),
      ),
    );
  }

  Future<void> stopAdvertising() => UniversalBlePeripheral.stopAdvertising();

  Future<void> notify({
    required String characteristicId,
    required Uint8List value,
    String? deviceId,
  }) => UniversalBlePeripheral.updateCharacteristicValue(
    characteristicId: characteristicId,
    value: value,
    deviceId: deviceId,
  );

  Future<PeripheralReadinessState> getAvailabilityState() => UniversalBlePeripheral.getAvailabilityState();

  Future<bool> get isReady async => (await getAvailabilityState()) == PeripheralReadinessState.ready;

  /// Stops listening and drops this server's read/write handlers (a handler
  /// another role's shadowed answers again). A role calls it when it stops,
  /// so nothing — another role's advertising error, a central's disconnect —
  /// reaches it any more.
  Future<void> dispose() async {
    final subs = [_connectionSub, _subscriptionSub, _advertisingSub];
    _connectionSub = null;
    _subscriptionSub = null;
    _advertisingSub = null;
    for (final sub in subs) {
      await sub?.cancel();
    }
    _readHandlers.forEach(SharedPeripheral.removeReadHandler);
    _writeHandlers.forEach(SharedPeripheral.removeWriteHandler);
    _readHandlers.clear();
    _writeHandlers.clear();
  }
}
