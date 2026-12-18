import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/services/help_assistant_outcome_tracker.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/menu.dart' show debugText;
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// One message in a help assistant conversation.
@immutable
class HelpAssistantTurn {
  final bool fromRider;
  final String text;

  const HelpAssistantTurn.rider(this.text) : fromRider = true;
  const HelpAssistantTurn.assistant(this.text) : fromRider = false;

  Map<String, String> toJson() => {'role': fromRider ? 'user' : 'assistant', 'content': text};
}

/// The rider's verdict on one stored answer.
class HelpAssistantAnswerFeedback {
  final String turnId;
  HelpAssistantRating? rating;
  final Set<HelpAssistantReason> reasons = {};

  HelpAssistantAnswerFeedback(this.turnId);
}

/// The conversation with the assistant, kept on this device for a week after
/// its last message, across restarts: closing the assistant and opening it
/// again, from any screen, goes on with it until the rider starts a new chat
/// or signs out. The side panel and the page share it.
class HelpAssistantConversation extends ChangeNotifier {
  /// Where the saved copy lives in the app's preferences.
  static const String storageKey = 'help_assistant_conversation';

  /// How long after its last message a conversation is kept.
  static const Duration keptFor = Duration(days: 7);

  static HelpAssistantConversation? _shared;

  /// The app's conversation, read from storage on first use.
  static HelpAssistantConversation get shared => _shared ??= HelpAssistantConversation.load(() => core.settings.prefs);

  /// Forgets [shared], so the next use reads storage again. Tests only.
  @visibleForTesting
  static void debugResetShared() => _shared = null;

  /// A conversation that is not saved anywhere.
  HelpAssistantConversation() : _prefs = null, _now = DateTime.now;

  /// The saved conversation, or an empty one when there is none, it is older
  /// than [keptFor], or it can't be read.
  HelpAssistantConversation.load(SharedPreferences Function() prefs, {DateTime Function()? now})
    : _prefs = prefs,
      _now = now ?? DateTime.now {
    _restore();
  }

  final SharedPreferences Function()? _prefs;
  final DateTime Function() _now;

  String _id = _uuidV4();

  /// Groups the conversation's questions in the stored history.
  String get id => _id;

  final List<HelpAssistantTurn> turns = [];

  /// Keyed by the answer's index in [turns]; answers the server didn't store
  /// have none and can't be rated.
  final Map<int, HelpAssistantAnswerFeedback> feedback = {};

  /// When the last message was added.
  DateTime? lastMessageAt;

  /// A question is on its way. Never saved: after a restart it isn't.
  bool sending = false;
  bool suggestSupport = false;
  bool escalated = false;

  void addTurn(HelpAssistantTurn turn) {
    turns.add(turn);
    lastMessageAt = _now();
  }

  /// Saves it and tells the open assistant something changed.
  void changed() {
    _save();
    notifyListeners();
  }

  /// Called when the assistant opens: a conversation whose last message is
  /// older than [keptFor] is gone.
  void dropIfExpired() {
    if (_expired) clear();
  }

  /// Sign-out clears it, so the next person on this device doesn't see it.
  void onAuthChange(AuthChangeEvent event) {
    if (event == AuthChangeEvent.signedOut) clear();
  }

  /// A new chat: nothing said yet, under a new id, and no saved copy.
  void clear() {
    _reset();
    _removeSaved();
    notifyListeners();
  }

  bool get _expired {
    final last = lastMessageAt;
    return last != null && _now().difference(last) > keptFor;
  }

  void _reset() {
    _id = _uuidV4();
    turns.clear();
    feedback.clear();
    lastMessageAt = null;
    sending = false;
    suggestSupport = false;
    escalated = false;
  }

  void _removeSaved() {
    final prefs = _prefs?.call();
    if (prefs == null) return;
    unawaited(
      prefs.remove(storageKey).then<void>(
        (_) {},
        onError: (Object e, StackTrace s) => recordError(e, s, context: 'HelpAssistantConversation.remove'),
      ),
    );
  }

  void _save() {
    final prefs = _prefs?.call();
    if (prefs == null) return;
    if (turns.isEmpty) return _removeSaved();
    final data = {
      'id': _id,
      'last_message_at': lastMessageAt?.toIso8601String(),
      'turns': [for (final t in turns) t.toJson()],
      'feedback': {
        for (final MapEntry(:key, :value) in feedback.entries)
          '$key': {
            'turn_id': value.turnId,
            'rating': value.rating?.name,
            'reasons': [for (final r in value.reasons) r.name],
          },
      },
      'suggest_support': suggestSupport,
      'escalated': escalated,
    };
    unawaited(
      prefs.setString(storageKey, jsonEncode(data)).then<void>(
        (_) {},
        onError: (Object e, StackTrace s) => recordError(e, s, context: 'HelpAssistantConversation.save'),
      ),
    );
  }

  void _restore() {
    final raw = _prefs?.call().getString(storageKey);
    if (raw == null) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      lastMessageAt = DateTime.tryParse(data['last_message_at'] as String? ?? '');
      if (lastMessageAt == null || _expired) {
        _reset();
        _removeSaved();
        return;
      }
      _id = data['id'] as String;
      for (final t in data['turns'] as List) {
        final turn = t as Map<String, dynamic>;
        final text = turn['content'] as String;
        turns.add(turn['role'] == 'user' ? HelpAssistantTurn.rider(text) : HelpAssistantTurn.assistant(text));
      }
      // A question that was still on its way when the app closed got no
      // answer: it's not part of the conversation.
      while (turns.isNotEmpty && turns.last.fromRider) {
        turns.removeLast();
      }
      for (final MapEntry(:key, :value) in (data['feedback'] as Map<String, dynamic>).entries) {
        final index = int.parse(key);
        if (index >= turns.length) continue;
        final f = value as Map<String, dynamic>;
        final rating = f['rating'] as String?;
        feedback[index] = HelpAssistantAnswerFeedback(f['turn_id'] as String)
          ..rating = rating == null ? null : HelpAssistantRating.values.byName(rating)
          ..reasons.addAll([for (final r in f['reasons'] as List) HelpAssistantReason.values.byName(r as String)]);
      }
      suggestSupport = data['suggest_support'] as bool? ?? false;
      escalated = data['escalated'] as bool? ?? false;
    } catch (e, s) {
      // A copy that can't be read costs the rider the old chat, nothing more.
      recordError(e, s, context: 'HelpAssistantConversation.restore');
      _reset();
      _removeSaved();
    }
  }
}

@immutable
class HelpAssistantReply {
  final String text;

  /// The assistant thinks a human should take over (bug, logs, purchase,
  /// or the problem is still unsolved).
  final bool suggestSupport;

  /// The stored answer's id, for rating it. Null when the server couldn't
  /// store it; that answer can't be rated.
  final String? turnId;

  const HelpAssistantReply({required this.text, required this.suggestSupport, this.turnId});
}

enum HelpAssistantRating { up, down }

/// Why an answer got a thumbs down. [wire] is what the server stores.
enum HelpAssistantReason {
  wrong('wrong'),
  unclear('unclear'),
  notSolved('not_solved'),
  tooLong('too_long');

  final String wire;
  const HelpAssistantReason(this.wire);
}

class HelpAssistantException implements Exception {
  final String message;
  const HelpAssistantException(this.message);

  @override
  String toString() => 'HelpAssistantException: $message';
}

/// The assistant is switched off server side (the function answered 503).
class HelpAssistantUnavailableException extends HelpAssistantException {
  const HelpAssistantUnavailableException() : super('The assistant is switched off');
}

typedef HelpAssistantContextBuilder = Future<Map<String, dynamic>> Function();
typedef HelpAssistantDiagnosticsBuilder = Future<String> Function();

/// Talks to the `help-assistant` edge function, which answers from
/// BikeControl's knowledge base with Claude. Works with an anonymous session,
/// so riders can ask before they have an account.
class HelpAssistantService {
  static const _function = 'help-assistant';
  static const _feedbackFunction = 'help-assistant-feedback';

  /// The edge function rejects longer conversations.
  static const maxTurns = 20;

  /// The edge function keeps the start and the end of longer logs.
  static const maxDiagnosticsChars = 60000;
  static const _diagnosticsHeadChars = 20000;

  final SupabaseClient _supabase;
  final HelpAssistantContextBuilder _contextBuilder;
  final HelpAssistantDiagnosticsBuilder _diagnosticsBuilder;

  /// Gathered once per service (one service per conversation): the same log
  /// on every turn keeps the server's prompt cache warm, and the slow gather
  /// (it scans the network) runs only once.
  Future<String?>? _diagnostics;

  /// Groups this conversation's questions in the stored history. Set from
  /// [HelpAssistantConversation.id], so a reopened assistant goes on with it.
  String conversationId = _uuidV4();

  /// Where the rider opened the assistant from, e.g. `help_center`.
  final String entryPoint;

  /// The screen the assistant was opened from, sent as `context.screen` with
  /// every question; null once the rider removed it, or without one.
  AssistantScreenContext? screen;

  /// Called with the conversation id after every answer, so a ride soon
  /// after can be reported (see [HelpAssistantOutcomeTracker]).
  final void Function(String conversationId) _onAnswered;

  HelpAssistantService({
    SupabaseClient? supabase,
    HelpAssistantContextBuilder? contextBuilder,
    HelpAssistantDiagnosticsBuilder? diagnosticsBuilder,
    this.entryPoint = 'help_center',
    this.screen,
    void Function(String conversationId)? onAnswered,
  }) : _supabase = supabase ?? core.supabase,
       _contextBuilder = contextBuilder ?? riderSetupContext,
       _diagnosticsBuilder = diagnosticsBuilder ?? debugText,
       _onAnswered = onAnswered ?? _rememberForOutcome;

  static void _rememberForOutcome(String conversationId) =>
      unawaited(core.helpAssistantOutcomes.remember(conversationId));

  /// Starts gathering the log ahead of the first question.
  void prefetchDiagnostics() => unawaited(diagnosticsPreview());

  /// The setup a question sends, for showing the rider before they ask.
  Future<Map<String, dynamic>> setupContext() => _contextBuilder();

  /// The request the next question sends after [conversation], for showing
  /// the rider before they ask: the same body [ask] builds, without the log
  /// (see [diagnosticsPreview]).
  Future<Map<String, dynamic>> requestPreview(List<HelpAssistantTurn> conversation) async =>
      _requestBody(conversation, await _contextBuilder());

  Map<String, dynamic> _requestBody(
    List<HelpAssistantTurn> conversation,
    Map<String, dynamic> context, {
    String? diagnostics,
  }) {
    var recent = conversation.length > maxTurns ? conversation.sublist(conversation.length - maxTurns) : conversation;
    // The function wants the rider first; trimming can leave an answer there.
    if (recent.isNotEmpty && !recent.first.fromRider) recent = recent.sublist(1);
    return {
      'messages': [for (final t in recent) t.toJson()],
      'context': {...context, 'screen': ?screen?.toJson()},
      'conversation_id': conversationId,
      'entry_point': entryPoint,
      'diagnostics': ?diagnostics,
    };
  }

  /// The log exactly as a question sends it when the rider shares it (the
  /// same cached gather), or null when it couldn't be read.
  Future<String?> diagnosticsPreview() => _diagnostics ??= _gatherDiagnostics();

  Future<String?> _gatherDiagnostics() async {
    try {
      return sanitizeDiagnostics(await _diagnosticsBuilder());
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.diagnostics');
      return null;
    }
  }

  Future<HelpAssistantReply> ask(List<HelpAssistantTurn> conversation, {bool shareDiagnostics = false}) async {
    try {
      await FeedbackSubmissionService(client: _supabase).ensureSession();
    } on FeedbackSubmissionException {
      // Recorded where it failed. Offline, or anonymous sign-in refused.
      throw const HelpAssistantException('Could not start a session');
    }

    final Map<String, dynamic> context;
    try {
      context = await _contextBuilder();
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.context');
      throw const HelpAssistantException('Could not read the setup');
    }

    final diagnostics = shareDiagnostics ? await diagnosticsPreview() : null;

    final FunctionResponse response;
    try {
      response = await _supabase.functions.invoke(
        _function,
        method: HttpMethod.post,
        body: _requestBody(conversation, context, diagnostics: diagnostics),
      );
    } on FunctionException catch (e, s) {
      // Switched off on purpose: not an error to report.
      if (e.status == 503) throw const HelpAssistantUnavailableException();
      await recordError(e, s, context: 'HelpAssistantService.ask');
      throw const HelpAssistantException('The assistant is not available');
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.ask');
      throw const HelpAssistantException('The assistant is not available');
    }

    final data = response.data;
    final text = data is Map ? data['reply'] : null;
    if (text is! String || text.trim().isEmpty) {
      throw const HelpAssistantException('The assistant sent no answer');
    }
    final turnId = data['turn_id'];
    _onAnswered(conversationId);
    return HelpAssistantReply(
      text: text.trim(),
      suggestSupport: data['suggest_support'] == true,
      turnId: turnId is String && turnId.isNotEmpty ? turnId : null,
    );
  }

  /// The rider's verdict on one answer. Sending again replaces it, so the
  /// reasons can follow the thumbs down.
  Future<void> rate(String turnId, HelpAssistantRating rating, {Set<HelpAssistantReason> reasons = const {}}) =>
      _sendFeedback({
        'action': 'rate',
        'turn_id': turnId,
        'rating': rating.name,
        'reasons': [
          if (rating == HelpAssistantRating.down)
            for (final r in HelpAssistantReason.values)
              if (reasons.contains(r)) r.wire,
        ],
      });

  /// The rider went on from this conversation to message support.
  Future<void> reportEscalation() => _sendFeedback({'action': 'escalate', 'conversation_id': conversationId});

  /// A successful ride ended at [rodeAt] after the conversation. True when
  /// the server saved it.
  Future<bool> reportOutcome(String conversationId, DateTime rodeAt) => _sendFeedback({
    'action': 'outcome',
    'conversation_id': conversationId,
    'rode_at': rodeAt.toUtc().toIso8601String(),
  });

  /// Feedback is best effort: a failure is recorded, never shown.
  Future<bool> _sendFeedback(Map<String, dynamic> body) async {
    try {
      await FeedbackSubmissionService(client: _supabase).ensureSession();
      await _supabase.functions.invoke(_feedbackFunction, method: HttpMethod.post, body: body);
      return true;
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.${body['action']}');
      return false;
    }
  }
}

/// The connection methods in use: switched on and offered for the current
/// trainer app and target. A switch left on from another app or target is
/// hidden in the app and starts nothing, so it is not reported either.
List<String> activeConnectionMethods() {
  final logic = core.logic;
  return [
    if (core.settings.getLocalEnabled() && logic.showLocalControl) 'Local',
    if (logic.isMyWhooshLinkEnabled) 'MyWhoosh Link',
    if (logic.isZwiftMdnsEnabled) 'Network (Zwift protocol)',
    if (logic.isZwiftBleEnabled) 'Bluetooth (Zwift protocol)',
    if (logic.isObpMdnsEnabled) 'OpenBikeControl (network)',
    if (logic.isObpBleEnabled) 'OpenBikeControl (Bluetooth)',
    if (logic.isObpBrowserEnabled) 'Browser extension',
    if (logic.isBc2BleEnabled) 'Bluetooth (CYCPLUS BC2)',
    if (logic.isRemoteControlEnabled) 'Remote control (Bluetooth)',
  ];
}

/// What the assistant gets to know about the rider's setup: platform,
/// version, trainer app, the connection methods in use and connected devices.
/// No identifiers, no logs.
Future<Map<String, dynamic>> riderSetupContext() async {
  final settings = core.settings;
  final methods = activeConnectionMethods();
  final devices = <String>{
    for (final d in core.connection.controllerDevices) d.toString(),
    for (final d in core.connection.proxyDevices) 'Trainer: $d',
  }.toList();

  String? version;
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } catch (e, s) {
    await recordError(e, s, context: 'riderSetupContext.packageInfo');
  }

  return {
    'platform': kIsWeb ? 'web' : Platform.operatingSystem,
    'app_version': ?version,
    'locale': Intl.getCurrentLocale(),
    'trainer_app': ?settings.getTrainerApp()?.name,
    'target_device': ?switch (settings.getLastTarget()?.name) {
      'thisDevice' => 'the same device as BikeControl',
      'otherDevice' => 'another device',
      _ => null,
    },
    if (methods.isNotEmpty) 'connection_methods': methods,
    if (devices.isNotEmpty) 'devices': devices,
    if (setupNeeds(core.connection.devices) case final needs when needs.isNotEmpty) 'setup_needed': needs,
    'app_links': [for (final link in AssistantAppLink.values) link.path],
    'is_pro': IAPManager.instance.isProEnabledForCurrentDevice,
    if (helpAssistantUiLabels(AppLocalizations.current) case final labels when labels.isNotEmpty) 'ui_labels': labels,
  };
}

/// The devices waiting for a setup or an unlock, so the assistant knows when
/// its "set up" action has something to open.
List<String> setupNeeds(Iterable<BaseDevice> devices) => [
  for (final d in devices)
    if (d.setupNeed case final need?)
      '$d: ${switch (need) {
        DeviceSetupNeed.setup => 'setup',
        DeviceSetupNeed.unlock => 'unlock',
        DeviceSetupNeed.confirmUnlock => 'unlock to confirm',
      }}',
];

/// The screens and buttons the assistant's knowledge names in English, as
/// this rider's app shows them — so a German answer says "Tasten bearbeiten",
/// not "Edit buttons". Only the names that differ; none in English.
Map<String, String> helpAssistantUiLabels(AppLocalizations l) => {
  for (final (english, shown) in [
    ('Ride', l.navRide),
    ('Devices', l.navDevices),
    ('Activity', l.activity),
    ('Settings', l.navSettings),
    ('Your buttons', l.rideYourButtons),
    ('Edit buttons', l.rideEditButtons),
    ('Connect', l.connect),
    ('Trainer app & connection', l.settingsTrainerAppConnection),
    ('Network troubleshooting', l.networkTroubleshootingTitle),
    ('Disconnect & forget', l.disconnectAndForget),
    ('Manage Ignored Devices', l.manageIgnoredDevices),
    ('Set up again', l.clickV2Onboarding_setUpAgain),
    ('Unlock now', l.unlock_unlockNow),
    ('Plan & account', l.planAccountTitle),
    ('Setup guide', l.onboardingMenuEntry),
  ])
    if (english != shown) english: shown,
};

String _uuidV4() {
  final random = Random.secure();
  final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

final _userIdPattern = RegExp(r' \(User ID: [^)]*\)');

/// An ID behind its label, as the purchase log lines write it
/// ("User ID: … at …", "Redeemed purchase ID: …").
final _labelledIdPattern = RegExp(
  r'\b((?:user|purchase|customer|account)[ _]?id\s*[:=]\s*)[^\s,;)\]]+',
  caseSensitive: false,
);

/// The store's anonymous purchase ID, wherever it turns up.
final _anonymousPurchaseIdPattern = RegExp(r'\$RCAnonymousID:\w+');

/// An account UUID right after "user", "account" or "customer". Bluetooth
/// service and device UUIDs stay: the assistant needs those.
final _accountUuidPattern = RegExp(
  r'\b((?:user|account|customer)\w*\W{1,3})[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b',
  caseSensitive: false,
);
final _emailPattern = RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+');

/// The log as the assistant gets it: without purchase and account IDs and
/// email addresses (the assistant doesn't need them) — the rest of each line
/// stays — and with the middle cut out of an oversized log so its summary and
/// its latest lines both survive.
String sanitizeDiagnostics(String raw) {
  var text = raw
      .replaceAll(_userIdPattern, '')
      .replaceAllMapped(_labelledIdPattern, (m) => '${m[1]}[id]')
      .replaceAll(_anonymousPurchaseIdPattern, '[id]')
      .replaceAllMapped(_accountUuidPattern, (m) => '${m[1]}[id]')
      .replaceAll(_emailPattern, '[email]')
      .trim();
  if (text.length > HelpAssistantService.maxDiagnosticsChars) {
    const head = HelpAssistantService._diagnosticsHeadChars;
    const tail = HelpAssistantService.maxDiagnosticsChars - head - 40;
    text = '${text.substring(0, head)}\n[… log shortened …]\n${text.substring(text.length - tail)}';
  }
  return text;
}
