import 'package:bike_control/bluetooth/peripheral_server.dart';
import 'package:universal_ble/universal_ble.dart';

/// Shared recovery for BLE peripheral emulators that advertise via a
/// [PeripheralServer]. The shared CoreBluetooth manager (or a stale
/// advertisement from a prior session) can already be advertising, making
/// CoreBluetooth reject `startAdvertising` with "Advertising has already
/// started." Mixing this in gives an emulator a one-shot stop+restart recovery
/// and a pre-emptive restart helper, without each emulator duplicating the guard.
///
/// Implementers provide the server and their own service-advertising call
/// (which carries that emulator's services / localName / scan-response config).
mixin PeripheralAdvertisingRecovery {
  PeripheralServer get advertisingServer;

  /// Start advertising THIS emulator's service(s) with its own config.
  Future<void> startServiceAdvertising();

  bool _recoveringAdvertising = false;
  bool _waitingForBluetooth = false;

  /// Whether an advertising-state report says Bluetooth went away under us:
  /// Android drops the whole GATT server with the adapter ("Bluetooth turned
  /// off", "Bluetooth was restarted") or refuses to advertise while it is off.
  static bool bluetoothWentAway(PeripheralAdvertisingState state, String? error) {
    if (state == PeripheralAdvertisingState.advertising || error == null) return false;
    final e = error.toLowerCase();
    return e.contains('bluetooth turned off') ||
        e.contains('bluetooth was restarted') ||
        e.contains('bluetooth is not enabled');
  }

  /// Once Bluetooth is back, registers this role's services again where the
  /// restart dropped them ([ensureServices]) and advertises again. Nothing
  /// else does it for a controller role: only the trainer bridge restarts
  /// itself, and it would advertise our UUID with no service behind it.
  /// Gives up when the role was stopped meanwhile ([stillWanted]). One wait at
  /// a time.
  Future<void> recoverAfterBluetoothRestart({
    required bool Function() stillWanted,
    required Future<void> Function() ensureServices,
  }) async {
    if (_waitingForBluetooth) return;
    _waitingForBluetooth = true;
    try {
      while (stillWanted() && !await advertisingServer.isReady) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (!stillWanted()) return;
      await ensureServices();
      await restartAdvertising();
    } finally {
      _waitingForBluetooth = false;
    }
  }

  /// Drop any stale/foreign advertisement, then (re)start ours. `stopAdvertising`
  /// is idempotent on Darwin, so this is safe to call when idle.
  Future<void> restartAdvertising() async {
    await advertisingServer.stopAdvertising();
    await startServiceAdvertising();
  }

  /// Recover from an "Advertising has already started" error by stopping and
  /// restarting our service once. Guarded so a persistent error cannot loop.
  /// Returns true if it handled the error (caller should then NOT also warn).
  Future<bool> recoverIfAlreadyAdvertising(String? error) async {
    final alreadyStarted = error?.toLowerCase().contains('already') ?? false;
    if (!alreadyStarted || _recoveringAdvertising) return false;
    _recoveringAdvertising = true;
    try {
      await advertisingServer.stopAdvertising();
      await startServiceAdvertising();
    } finally {
      _recoveringAdvertising = false;
    }
    return true;
  }
}
