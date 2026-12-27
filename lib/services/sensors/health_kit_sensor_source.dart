import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:bike_control/main.dart';

import 'health_kit_channel.dart';
import 'sensor_hub.dart';
import 'sensor_quantity.dart';
import 'sensor_reading.dart';
import 'sensor_source.dart';

/// Heart rate from Apple Health — the only way AirPods Pro 3 (or an Apple
/// Watch) can reach BikeControl, since neither advertises `0x180D`.
///
/// Transport and parsing only, like `BleSensorSource`: selection, staleness
/// and fallback stay the hub's business. Lifecycle mirrors a strap —
/// registered ⇔ the native session/query is running.
class HealthKitSensorSource extends SensorSource {
  HealthKitSensorSource({required HealthKitChannel channel, this.log}) : _channel = channel;

  /// The support log, so a bundle shows which native path ran and whether a
  /// single sample ever arrived.
  final void Function(String line)? log;

  static const sourceId = 'healthkit';

  final HealthKitChannel _channel;
  final _reading = ValueNotifier<SensorReading?>(null);
  final _mode = ValueNotifier<HealthKitMode?>(null);
  StreamSubscription<HealthKitEvent>? _subscription;

  @override
  String get id => sourceId;

  /// Apple's product name, like a strap's advertised name — not localised.
  @override
  String get displayName => 'Apple Health';

  @override
  Set<SensorQuantity> get provides => const {SensorQuantity.heartRate};

  /// Passive delivery is batched and lags a strap by a lot; a 5 s window
  /// would flap continuously (see `SensorHub.healthKitTtl`).
  @override
  Duration get ttl => SensorHub.healthKitTtl;

  /// Which native path is live — null until `start` reports it and again
  /// after `stop`. The UI uses `passive` to explain a sparse tile.
  ValueListenable<HealthKitMode?> get mode => _mode;

  @override
  ValueListenable<SensorReading?> readingFor(SensorQuantity quantity) => _reading;

  /// Whether the native session/query has been asked to run.
  bool get isRunning => _subscription != null;

  Future<HealthKitAuthorization> authorize() => _channel.authorize();

  @override
  Future<void> start() async {
    if (_subscription != null) return;
    final subscription = _channel.events.listen(
      _onEvent,
      // Recorded, never fatal: the hub's drop-out path produces the visible
      // state if samples stop, exactly as for a strap that stops notifying.
      onError: (Object e, StackTrace s) {
        log?.call('HealthKit: native error — $e');
        recordError(e, s, context: 'HealthKitSensorSource.events');
      },
      cancelOnError: false,
    );
    _subscription = subscription;
    try {
      await _channel.start();
    } catch (e, s) {
      // Never throws out of start(): a rejected native start (permission
      // revoked mid-session, HealthKit unavailable, …) must leave the
      // source retryable rather than wedge it — tear the subscription back
      // down so a later start() tries the native side again instead of
      // silently no-op'ing on the `_subscription != null` guard above.
      await subscription.cancel();
      _subscription = null;
      recordError(e, s, context: 'HealthKitSensorSource.start');
    }
  }

  @override
  Future<void> stop() async {
    final subscription = _subscription;
    if (subscription == null) return;
    _subscription = null;
    // Cleared rather than left to be served stale past the TTL — same
    // contract as `Connection._unregisterSensorSource` relies on.
    _reading.value = null;
    _mode.value = null;
    _loggedFirstSample = false;
    // Both leave before the first await: a start() right behind this must
    // reach the native side after the stop, or the stop ends its session.
    await Future.wait([subscription.cancel(), _channel.stop()]);
  }

  bool _loggedFirstSample = false;

  void _onEvent(HealthKitEvent event) {
    switch (event) {
      case HealthKitModeEvent(:final mode):
        _setMode(mode);
      case HealthKitSample(:final bpm, :final at, :final mode):
        _setMode(mode);
        if (!_loggedFirstSample) {
          _loggedFirstSample = true;
          log?.call('HealthKit: first sample (${mode.name})');
        }
        // Two native paths can deliver the same reading on iOS 26+ (the
        // session and the query that sees an Apple Watch workout); a late
        // copy of an older sample must not move the reading back in time.
        final current = _reading.value;
        if (current != null && at.isBefore(current.timestamp)) return;
        _reading.value = SensorReading(bpm, at);
    }
  }

  void _setMode(HealthKitMode mode) {
    if (_mode.value != mode) log?.call('HealthKit: mode=${mode.name}');
    _mode.value = mode;
  }
}
