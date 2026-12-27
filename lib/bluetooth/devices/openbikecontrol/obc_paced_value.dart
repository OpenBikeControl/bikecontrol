import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter/foundation.dart';

bool _analogBudgetErrorReported = false;

/// The same budget a button press runs on: an analog value stops once the
/// daily command limit is used up. Updates themselves don't spend commands.
bool obcAnalogValueAllowed() {
  try {
    return IAPManager.instance.canExecuteCommand;
  } catch (e, s) {
    // Not ready yet (e.g. before the purchase state is known): let it through,
    // as a press would be. Values go out every few milliseconds: report once.
    if (!_analogBudgetErrorReported) {
      _analogBudgetErrorReported = true;
      recordError(e, s, context: 'obcAnalogValueAllowed');
    }
    return true;
  }
}

/// Sends one analog OpenBikeControl value (how far a paddle is pulled) to the
/// connected apps, paced the way the protocol asks for.
///
/// Every source (a Zwift Ride, a Zwift Play pod) reports an amount; [encode]
/// turns the amounts of all sources into the one byte that goes out.
///
/// Sent whenever the encoded value changes, at most once per [minInterval]
/// (≤ 30 Hz); a value that changes inside the window is sent when the window
/// closes, so the app always ends on the settled value. [noneValue] goes out
/// when the last source goes away or the value is no longer allowed. The
/// protocol needs no heartbeat, so a held value is not repeated unless a
/// [refreshInterval] is given.
abstract class ObcPacedValueBroadcaster<S extends Object> {
  ObcPacedValueBroadcaster({
    required Iterable<S> Function() sinks,
    bool Function() isAllowed = obcAnalogValueAllowed,
    this.minInterval = const Duration(milliseconds: 34),
    this.refreshInterval,
  }) : _sinks = sinks,
       _isAllowed = isAllowed;

  final Iterable<S> Function() _sinks;
  final bool Function() _isAllowed;

  /// 34 ms rather than 33.3 so no one-second window can hold a 31st message.
  final Duration minInterval;

  /// How often a held value is repeated; null never repeats. Longer than
  /// [minInterval], so a repeat never breaks the rate limit.
  final Duration? refreshInterval;

  final Map<Object, double> _amounts = {};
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

  /// What is sent when no source reports any more.
  @protected
  int get noneValue;

  /// The value for what the sources report, each as it was given to [report].
  @protected
  int encode(Iterable<double> amounts);

  /// Whether [value] is worth telling an app that connects later.
  @protected
  bool isActive(int value);

  /// Whether a held [value] is repeated every [refreshInterval].
  @protected
  bool isRepeated(int value);

  /// The app on the other end of [sink], once it sent its App Information.
  @protected
  ValueListenable<AppInfo?> appOf(S sink);

  /// Whether [sink] can send right now and its app asked for this value.
  @protected
  bool reaches(S sink);

  @protected
  Future<void> sendTo(S sink, int value);

  /// Names the value in error reports.
  @protected
  String get errorContext;

  /// Whether any connected app gets this value right now.
  bool get reachesAnApp => _sinks().any(reaches);

  /// Notes what [source] reports now. A non-finite amount counts as at rest.
  @protected
  void report(Object source, double amount) {
    _amounts[source] = amount.isFinite ? amount : 0.0;
    _offer(_target());
  }

  /// [source] no longer reports: it disconnected, or its inputs were given
  /// another action.
  void remove(Object source) {
    if (_amounts.remove(source) == null) return;
    _offer(_target());
  }

  /// Follows the connection's device events: a device that is no longer
  /// connected stops reporting.
  void watchDevices(Stream<BaseDevice> deviceChanges) {
    final sub = deviceChanges.listen((device) {
      if (!device.isConnected) remove(device);
    });
    _disposers.add(sub.cancel);
  }

  /// An app connecting later gets the current value at once instead of
  /// waiting for a paddle to move.
  void watchApps(Iterable<S> sinks) {
    for (final sink in sinks) {
      void onApp() {
        final value = _lastSent;
        if (value == null || !isActive(value) || !reaches(sink)) return;
        _deliver(sink, value);
      }

      final app = appOf(sink);
      app.addListener(onApp);
      _disposers.add(() => app.removeListener(onApp));
    }
  }

  void dispose() {
    _cooldown?.cancel();
    _refresh?.cancel();
    _amounts.clear();
    _pending = null;
    for (final d in _disposers) {
      d();
    }
    _disposers.clear();
  }

  int _target() => _amounts.isEmpty || !_isAllowed() ? noneValue : encode(_amounts.values);

  void _offer(int value) {
    _pending = value;
    if (!(_cooldown?.isActive ?? false)) _flush();
  }

  void _flush() {
    final value = _pending;
    _pending = null;
    if (value == null || value == _lastSent) return;
    // Nothing was ever announced, so there is nothing to retract.
    if (_lastSent == null && value == noneValue) return;
    _send(value);
  }

  void _send(int value) {
    _lastSent = value;
    for (final sink in _sinks()) {
      if (reaches(sink)) _deliver(sink, value);
    }
    _cooldown?.cancel();
    _cooldown = Timer(minInterval, _flush);
    _refresh?.cancel();
    final refresh = refreshInterval;
    _refresh = refresh == null || !isRepeated(value)
        ? null
        : Timer(refresh > minInterval ? refresh : minInterval, () {
            // A change is already waiting for its window; it goes out first.
            if (_pending == null && _lastSent == value) _send(value);
          });
  }

  void _deliver(S sink, int value) {
    unawaited(
      sendTo(sink, value).catchError((Object e, StackTrace s) {
        recordError(e, s, context: errorContext);
      }),
    );
  }
}
