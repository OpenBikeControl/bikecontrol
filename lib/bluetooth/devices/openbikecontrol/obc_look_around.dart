import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';

/// An OpenBikeControl transport (BLE or network) that can carry the `0x1C`
/// Look Around value to the app connected to it.
abstract interface class LookAroundSink {
  /// The app on the other end, once it sent its App Information.
  ValueListenable<AppInfo?> get connectedApp;

  /// An app is attached and a message can go out right now.
  bool get canSendLookAround;

  /// Sends a button-state message carrying only `0x1C` = [value].
  Future<void> sendLookAround(int value);
}

/// Whether [app] gets `0x1C` at all: only when it listed it in its App
/// Information. An app that predates it may reject a message with an ID it
/// doesn't know, and one that sent an empty list ("all buttons") did not ask
/// for it either.
bool appWantsLookAround(AppInfo app) => app.supportsLookAround;

/// Whether [button] has analog travel Look Around can be read from. Today
/// that is the paddles of the Zwift Play and Zwift Ride; every other button
/// only knows pressed and released, which says nothing about how far to look.
bool carriesLookAround(ControllerButton button) => ZwiftPaddle.isPaddle(button);

/// Whether the active keymap puts Look Around on [button], on any trigger.
/// Such an input is read as travel only: it presses nothing and steers
/// nothing (the protocol forbids both for an input assigned to `0x1C`).
bool isAssignedToLookAround(ControllerButton button) {
  final keymap = core.actionHandler.supportedApp?.keymap;
  if (keymap == null) return false;
  return keymap.getKeyPairs(button).any((kp) => kp.inGameAction == InGameAction.lookAround);
}

/// What a *press* mapped to Look Around comes to: nothing. `0x1C` is a value,
/// and a button that only knows pressed and released has none to send (its
/// `0x01` is a no-op for the app). The paddles never get here: assigned to
/// Look Around they stream their travel instead of pressing.
const lookAroundNeedsAnalogInput = 'Look Around needs a paddle with analog travel';

/// The look amount of a left and a right input pulled [left] and [right] of
/// their full travel (0..1 each): right minus left, −1 (fully left) to +1
/// (fully right).
double lookAmount({required double left, required double right}) => (right - left).clamp(-1.0, 1.0);

/// The same budget a button press runs on: looking stops once the daily
/// command limit is used up. Updates themselves don't spend commands.
bool obcLookAroundAllowed() {
  try {
    return IAPManager.instance.canExecuteCommand;
  } catch (_) {
    return true;
  }
}

/// Sends how far the rider looks to the side to the connected OpenBikeControl
/// apps as `0x1C` Look Around — only to apps that listed `0x1C`.
///
/// The amount is right travel minus left travel over every source (a Zwift
/// Ride reports both paddles, two Zwift Play pods one each), see [lookAmount].
///
/// Sent whenever the encoded value changes, at most once per [minInterval]
/// (≤ 30 Hz); a value that changes inside the window is sent when the window
/// closes, so the app always ends on the settled value. Released paddles send
/// `0x80`; `0x00` goes out when the last source goes away or looking is no
/// longer allowed. While the view is held off centre the value is repeated
/// every [refreshInterval], for apps that return to centre when a sender
/// goes quiet.
class ObcLookAroundBroadcaster {
  ObcLookAroundBroadcaster({
    required Iterable<LookAroundSink> Function() sinks,
    bool Function() isAllowed = obcLookAroundAllowed,
    this.minInterval = const Duration(milliseconds: 34),
    this.refreshInterval = const Duration(milliseconds: 100),
  }) : _sinks = sinks,
       _isAllowed = isAllowed;

  final Iterable<LookAroundSink> Function() _sinks;
  final bool Function() _isAllowed;

  /// 34 ms rather than 33.3 so no one-second window can hold a 31st message.
  final Duration minInterval;

  /// How often a held, off-centre value is repeated; null never repeats.
  /// Longer than [minInterval], so a repeat never breaks the rate limit.
  final Duration? refreshInterval;

  final Map<Object, ({double left, double right})> _travel = {};
  final List<VoidCallback> _disposers = [];

  /// The last value that went out; null until the first one did.
  int? _lastSent;

  /// The newest value waiting for the rate-limit window to close.
  int? _pending;
  Timer? _cooldown;
  Timer? _refresh;

  /// The last value that went out, for tests and diagnostics.
  @visibleForTesting
  int? get lastSent => _lastSent;

  /// Reports how far [source]'s left and right inputs are pulled, each 0
  /// (at rest) to 1 (full travel). At rest it keeps looking straight ahead.
  void setTravel(Object source, {double left = 0, double right = 0}) {
    _travel[source] = (left: _unit(left), right: _unit(right));
    _offer(_target());
  }

  /// [source] no longer looks around: it disconnected, or its inputs were
  /// given another action.
  void remove(Object source) {
    if (_travel.remove(source) == null) return;
    _offer(_target());
  }

  /// Follows the connection's device events: a device that is no longer
  /// connected stops looking.
  void watchDevices(Stream<BaseDevice> deviceChanges) {
    final sub = deviceChanges.listen((device) {
      if (!device.isConnected) remove(device);
    });
    _disposers.add(sub.cancel);
  }

  /// An app connecting later gets the current value at once instead of
  /// waiting for a paddle to move.
  void watchApps(Iterable<LookAroundSink> sinks) {
    for (final sink in sinks) {
      void onApp() {
        final value = _lastSent;
        if (value == null || !_isLook(value) || !_reaches(sink)) return;
        _sendTo(sink, value);
      }

      sink.connectedApp.addListener(onApp);
      _disposers.add(() => sink.connectedApp.removeListener(onApp));
    }
  }

  void dispose() {
    _cooldown?.cancel();
    _refresh?.cancel();
    _travel.clear();
    _pending = null;
    for (final d in _disposers) {
      d();
    }
    _disposers.clear();
  }

  int _target() {
    if (_travel.isEmpty || !_isAllowed()) return OpenBikeProtocolParser.LOOK_AROUND_NONE;
    var left = 0.0;
    var right = 0.0;
    for (final travel in _travel.values) {
      left += travel.left;
      right += travel.right;
    }
    return OpenBikeProtocolParser.encodeLookAround(lookAmount(left: left, right: right));
  }

  void _offer(int value) {
    _pending = value;
    if (!(_cooldown?.isActive ?? false)) _flush();
  }

  void _flush() {
    final value = _pending;
    _pending = null;
    if (value == null || value == _lastSent) return;
    // Nothing was ever announced, so there is nothing to retract.
    if (_lastSent == null && value == OpenBikeProtocolParser.LOOK_AROUND_NONE) return;
    _send(value);
  }

  void _send(int value) {
    _lastSent = value;
    for (final sink in _sinks()) {
      if (_reaches(sink)) _sendTo(sink, value);
    }
    _cooldown?.cancel();
    _cooldown = Timer(minInterval, _flush);
    _refresh?.cancel();
    final refresh = refreshInterval;
    _refresh = refresh == null || !_isLook(value) || value == OpenBikeProtocolParser.LOOK_AROUND_CENTER
        ? null
        : Timer(refresh > minInterval ? refresh : minInterval, () {
            // A change is already waiting for its window; it goes out first.
            if (_pending == null && _lastSent == value) _send(value);
          });
  }

  bool _reaches(LookAroundSink sink) {
    final app = sink.connectedApp.value;
    return app != null && sink.canSendLookAround && appWantsLookAround(app);
  }

  void _sendTo(LookAroundSink sink, int value) {
    unawaited(
      sink.sendLookAround(value).catchError((Object e, StackTrace s) {
        recordError(e, s, context: 'ObcLookAround.send');
      }),
    );
  }

  static double _unit(double travel) => travel.isFinite ? travel.clamp(0.0, 1.0) : 0.0;

  static bool _isLook(int value) => value >= 0x02 && value <= 0xFE;
}
