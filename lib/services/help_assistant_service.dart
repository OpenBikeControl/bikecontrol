import 'dart:io';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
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

@immutable
class HelpAssistantReply {
  final String text;

  /// The assistant thinks a human should take over (bug, logs, purchase,
  /// or the problem is still unsolved).
  final bool suggestSupport;

  const HelpAssistantReply({required this.text, required this.suggestSupport});
}

class HelpAssistantException implements Exception {
  final String message;
  const HelpAssistantException(this.message);

  @override
  String toString() => 'HelpAssistantException: $message';
}

typedef HelpAssistantContextBuilder = Future<Map<String, dynamic>> Function();

/// Talks to the `help-assistant` edge function, which answers from
/// BikeControl's knowledge base with Claude. Works with an anonymous session,
/// so riders can ask before they have an account.
class HelpAssistantService {
  static const _function = 'help-assistant';

  /// The edge function rejects longer conversations.
  static const maxTurns = 20;

  final SupabaseClient _supabase;
  final HelpAssistantContextBuilder _contextBuilder;

  HelpAssistantService({SupabaseClient? supabase, HelpAssistantContextBuilder? contextBuilder})
    : _supabase = supabase ?? core.supabase,
      _contextBuilder = contextBuilder ?? riderSetupContext;

  Future<HelpAssistantReply> ask(List<HelpAssistantTurn> conversation) async {
    await FeedbackSubmissionService(client: _supabase).ensureSession();

    var recent = conversation.length > maxTurns ? conversation.sublist(conversation.length - maxTurns) : conversation;
    // The function wants the rider first; trimming can leave an answer there.
    if (recent.isNotEmpty && !recent.first.fromRider) recent = recent.sublist(1);

    final Map<String, dynamic> context;
    try {
      context = await _contextBuilder();
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.context');
      throw const HelpAssistantException('Could not read the setup');
    }

    final FunctionResponse response;
    try {
      response = await _supabase.functions.invoke(
        _function,
        method: HttpMethod.post,
        body: {'messages': [for (final t in recent) t.toJson()], 'context': context},
      );
    } catch (e, s) {
      await recordError(e, s, context: 'HelpAssistantService.ask');
      throw const HelpAssistantException('The assistant is not available');
    }

    final data = response.data;
    final text = data is Map ? data['reply'] : null;
    if (text is! String || text.trim().isEmpty) {
      throw const HelpAssistantException('The assistant sent no answer');
    }
    return HelpAssistantReply(text: text.trim(), suggestSupport: data['suggest_support'] == true);
  }
}

/// What the assistant gets to know about the rider's setup: platform,
/// version, trainer app, enabled connection methods and connected devices.
/// No identifiers, no logs.
Future<Map<String, dynamic>> riderSetupContext() async {
  final settings = core.settings;
  final methods = <String>[
    if (settings.getLocalEnabled()) 'Local',
    if (settings.getMyWhooshLinkEnabled()) 'MyWhoosh Link',
    if (settings.getZwiftMdnsEmulatorEnabled()) 'Network (Zwift protocol)',
    if (settings.getZwiftBleEmulatorEnabled()) 'Bluetooth (Zwift protocol)',
    if (settings.getObpMdnsEnabled()) 'OpenBikeControl (network)',
    if (settings.getObpBleEnabled()) 'OpenBikeControl (Bluetooth)',
    if (settings.getObpBrowserEnabled()) 'Browser extension',
    if (settings.getRemoteControlEnabled()) 'Remote control (Bluetooth)',
  ];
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
    'is_pro': IAPManager.instance.isProEnabledForCurrentDevice,
  };
}
