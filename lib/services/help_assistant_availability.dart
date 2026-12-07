import 'dart:async';
import 'dart:io' show SocketException;

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' show ClientException;
import 'package:shared_preferences/shared_preferences.dart';

/// Reads the server's switch for the help assistant (`help_assistant_settings`
/// on Supabase): true when it is on, false when it is off or paused by the
/// daily budget, null when the row is missing (on, by default).
typedef HelpAssistantSwitchFetcher = Future<bool?> Function();

/// Whether the help assistant is on, server side. Every entry point listens
/// to [available] and hides while it is false, so the assistant can be turned
/// off (cost, bad answers) without an app update.
///
/// Checked at launch, every [interval] and when the app comes back to the
/// foreground. The last answer is remembered for the next launch; a fresh
/// install shows nothing until the first check says the assistant is on.
/// When offline, the last answer stands.
class HelpAssistantAvailability {
  HelpAssistantAvailability({HelpAssistantSwitchFetcher? fetch, this.interval = const Duration(minutes: 30)})
    : _fetch = fetch ?? _fetchFromSupabase;

  static const String prefsKey = 'help_assistant_available';

  final HelpAssistantSwitchFetcher _fetch;
  final Duration interval;

  /// True until [start] loads the remembered answer, so a widget built
  /// without a running app (tests, renders) shows the assistant.
  final ValueNotifier<bool> available = ValueNotifier(true);

  SharedPreferences? _prefs;
  Timer? _timer;
  Future<void>? _inFlight;

  /// Loads the remembered answer, checks now, and again every [interval].
  void start(SharedPreferences prefs) {
    _prefs = prefs;
    available.value = prefs.getBool(prefsKey) ?? false;
    unawaited(refresh());
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
  }

  /// Asks the server now. Overlapping calls share one request.
  Future<void> refresh() => _inFlight ??= _refresh().whenComplete(() => _inFlight = null);

  Future<void> _refresh() async {
    final bool? enabled;
    try {
      enabled = await _fetch();
    } on SocketException {
      return; // Offline: the last answer stands.
    } on ClientException {
      return;
    } on TimeoutException {
      return;
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantAvailability.refresh');
      return;
    }
    _set(enabled ?? true);
  }

  /// The function answered that the assistant is off: hide it now rather
  /// than at the next check.
  void markUnavailable() => _set(false);

  void _set(bool value) {
    available.value = value;
    unawaited(_prefs?.setBool(prefsKey, value));
  }

  void dispose() {
    _timer?.cancel();
    available.dispose();
  }

  static Future<bool?> _fetchFromSupabase() async {
    final row = await core.supabase
        .from('help_assistant_settings')
        .select('enabled, paused_until')
        .maybeSingle()
        .timeout(const Duration(seconds: 10));
    return readSwitchRow(row, DateTime.now());
  }

  /// The switch from its row: off when `enabled` is false, or while
  /// `paused_until` (set when the day's budget is used up) lies after [now].
  @visibleForTesting
  static bool? readSwitchRow(Map<String, dynamic>? row, DateTime now) {
    final enabled = row?['enabled'];
    if (enabled is! bool) return null;
    if (!enabled) return false;
    final pausedUntil = row?['paused_until'];
    final until = pausedUntil is String ? DateTime.tryParse(pausedUntil) : null;
    return until == null || !until.isAfter(now);
  }
}
