import 'dart:convert';

import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which limit Zone mode is holding.
enum ZoneEdge { floor, ceiling }

/// What Zone mode is doing right now.
enum ZonePhase {
  /// Off, or nothing to watch (no trainer under BikeControl's control).
  off,

  /// In SIM, watching power against the range.
  watching,

  /// The rider stopped pedalling: nothing triggers, the timer is reset.
  paused,

  /// Asleep while ERG it did not set runs (the trainer app's workout,
  /// Power Lock, the rider's own ERG).
  standby,

  /// Holding a limit in ERG, counting down to the hand-back.
  enforcing,

  /// Just handed back to SIM; won't trigger again until this runs out.
  grace,
}

/// A snapshot of Zone mode for the screens: the phase and, while
/// enforcing or in grace, what it holds and how long is left.
@immutable
class ZoneModeStatus {
  const ZoneModeStatus._(this.phase, {this.edge, this.targetW, this.remaining});

  const ZoneModeStatus.off() : this._(ZonePhase.off);
  const ZoneModeStatus.watching() : this._(ZonePhase.watching);
  const ZoneModeStatus.paused() : this._(ZonePhase.paused);
  const ZoneModeStatus.standby() : this._(ZonePhase.standby);

  const ZoneModeStatus.enforcing({
    required ZoneEdge edge,
    required int targetW,
    required Duration remaining,
  }) : this._(ZonePhase.enforcing, edge: edge, targetW: targetW, remaining: remaining);

  const ZoneModeStatus.grace({required Duration remaining}) : this._(ZonePhase.grace, remaining: remaining);

  final ZonePhase phase;
  final ZoneEdge? edge;
  final int? targetW;
  final Duration? remaining;

  bool get enforcing => phase == ZonePhase.enforcing;

  /// Whether Zone mode is switched on and has a trainer to watch.
  bool get active => phase != ZonePhase.off;

  Map<String, dynamic> toJson() => {
    'phase': phase.name,
    if (edge != null) 'edge': edge!.name,
    if (targetW != null) 'targetW': targetW,
    if (remaining != null) 'remainingS': remaining!.inSeconds,
  };

  /// Permissive, for the overlay's cross-isolate messages.
  factory ZoneModeStatus.fromJson(Object? json) {
    if (json is! Map) return const ZoneModeStatus.off();
    final phase = ZonePhase.values.firstWhere((p) => p.name == json['phase'], orElse: () => ZonePhase.off);
    final edge = ZoneEdge.values.where((e) => e.name == json['edge']).firstOrNull;
    final target = (json['targetW'] as num?)?.toInt();
    final seconds = (json['remainingS'] as num?)?.toInt();
    final remaining = seconds == null ? null : Duration(seconds: seconds);
    return switch (phase) {
      ZonePhase.enforcing when edge != null && target != null && remaining != null => ZoneModeStatus.enforcing(
        edge: edge,
        targetW: target,
        remaining: remaining,
      ),
      ZonePhase.grace when remaining != null => ZoneModeStatus.grace(remaining: remaining),
      ZonePhase.enforcing || ZonePhase.grace => const ZoneModeStatus.watching(),
      _ => ZoneModeStatus._(phase),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ZoneModeStatus &&
      other.phase == phase &&
      other.edge == edge &&
      other.targetW == targetW &&
      other.remaining == remaining;

  @override
  int get hashCode => Object.hash(phase, edge, targetW, remaining);

  @override
  String toString() => 'ZoneModeStatus(${phase.name}, $edge, $targetW W, $remaining)';
}

/// "0:24" — a countdown as riders read it.
String formatZoneCountdown(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Zone mode's stored settings and its live status, shared by the settings
/// page, Ride and the overlay.
///
/// The engine that watches power and drives the trainer publishes [status]
/// and installs [onRelease]; the screens only read and ask.
class ZoneModeController extends ChangeNotifier {
  /// [prefs] is read lazily and may return null until settings are ready
  /// (early startup, tests): the defaults apply until then, in memory.
  ZoneModeController(this._prefs, {int? Function()? ftpWatts, bool Function()? proEnabled})
    : _ftpWatts = ftpWatts,
      _proEnabled = proEnabled,
      _config = null;

  static const _key = 'zone_mode_config';

  final SharedPreferences? Function() _prefs;
  final int? Function()? _ftpWatts;
  final bool Function()? _proEnabled;
  ZoneModeConfig? _config;

  ZoneModeConfig get config {
    final loaded = _config;
    if (loaded != null) return loaded;
    final prefs = _prefs();
    if (prefs == null) return const ZoneModeConfig();
    return _config = _load(prefs);
  }

  /// The rider's FTP, for ranges set in percent or as a zone.
  int? get ftpWatts => _ftpWatts?.call();

  /// The range in watts now, or null when there is none to hold (both
  /// limits off, or a percent or zone range with no FTP set).
  ZoneRange? get range => config.resolve(ftpWatts: config.unit.needsFtp ? ftpWatts : null);

  /// Zone mode is Pro, like the virtual shifting it rides on.
  bool get proEnabled => _proEnabled?.call() ?? true;

  /// Whether switching Zone mode on would hold anything: Pro, and a range.
  bool get usable => proEnabled && range != null;

  /// What Zone mode is doing; [ZonePhase.off] until the engine runs.
  final ValueNotifier<ZoneModeStatus> status = ValueNotifier(const ZoneModeStatus.off());

  /// Hands the trainer back to SIM early. Installed by the engine.
  VoidCallback? onRelease;

  static ZoneModeConfig _load(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return const ZoneModeConfig();
    try {
      final json = jsonDecode(raw);
      return json is Map<String, dynamic> ? ZoneModeConfig.fromJson(json) : const ZoneModeConfig();
    } on FormatException {
      return const ZoneModeConfig();
    }
  }

  Future<void> update(ZoneModeConfig Function(ZoneModeConfig) change) async {
    final current = config;
    final next = change(current);
    if (next == current) return;
    _config = next;
    notifyListeners();
    await _prefs()?.setString(_key, jsonEncode(next.toJson()));
  }

  Future<void> setEnabled(bool enabled) => update((c) => c.copyWith(enabled: enabled));

  /// Hands back to SIM now, while enforcing.
  void release() {
    if (status.value.enforcing) onRelease?.call();
  }

  @override
  void dispose() {
    status.dispose();
    super.dispose();
  }
}
