import 'dart:convert';

import 'package:bike_control/main.dart' show recordError;
import 'package:shared_preferences/shared_preferences.dart';

/// Reports a successful ride within 24 hours of a help assistant
/// conversation: the strongest hint that the answer solved the problem.
///
/// Answered conversations are kept in [SharedPreferences] with the time of
/// their latest answer, so a ride after an app restart still counts. Each
/// successful session (see `FeedbackPromptService.successfulSessions`)
/// reports every conversation answered in the 24 hours before it ended, once.
class HelpAssistantOutcomeTracker {
  static const prefsKey = 'help_assistant_pending_outcomes';
  static const window = Duration(hours: 24);

  final SharedPreferences prefs;
  final DateTime Function() now;

  /// Sends one outcome; true when it was saved.
  final Future<bool> Function(String conversationId, DateTime rodeAt) send;

  HelpAssistantOutcomeTracker({required this.prefs, required this.send, this.now = DateTime.now});

  Future<void> remember(String conversationId) async {
    try {
      final pending = _read()..[conversationId] = now();
      await _write(pending);
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantOutcomeTracker.remember');
    }
  }

  Future<void> onSuccessfulSession(DateTime endedAt) async {
    try {
      final pending = _read();
      for (final entry in pending.entries.toList()) {
        final answeredAt = entry.value;
        if (endedAt.difference(answeredAt) > window) {
          pending.remove(entry.key);
        } else if (!endedAt.isBefore(answeredAt) && await send(entry.key, endedAt)) {
          pending.remove(entry.key);
        }
      }
      await _write(pending);
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantOutcomeTracker.onSuccessfulSession');
    }
  }

  Map<String, DateTime> _read() {
    final raw = prefs.getString(prefsKey);
    if (raw == null) return {};
    try {
      return {
        for (final item in jsonDecode(raw) as List)
          (item as Map)['id'] as String: DateTime.parse(item['at'] as String),
      };
    } on FormatException {
      return {};
    } on TypeError {
      return {};
    }
  }

  Future<void> _write(Map<String, DateTime> pending) => prefs.setString(
    prefsKey,
    jsonEncode([
      for (final e in pending.entries) {'id': e.key, 'at': e.value.toUtc().toIso8601String()},
    ]),
  );
}
