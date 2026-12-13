import 'dart:async';
import 'dart:convert' show JsonEncoder;

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/pages/help_assistant/assistant_mark.dart';
import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:bike_control/pages/help_assistant/assistant_suggestions.dart';
import 'package:bike_control/pages/click_v2_onboarding.dart';
import 'package:bike_control/pages/network_troubleshooting_page.dart';
import 'package:bike_control/pages/onboarding/onboarding_page.dart';
import 'package:bike_control/pages/plan/plan_account_page.dart';
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/pages/support_chat/support_chat_page.dart';
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/services/telemetry_snapshot.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/menu.dart' show debugText;
import 'package:bike_control/widgets/ui/bk_bottom_sheet.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// A chat with the AI help assistant. Answers come from the `help-assistant`
/// edge function. Each answer can be rated; when the assistant suggests human
/// support, or the rider rates an answer down, a button hands the rider over
/// to the support chat with their first question prefilled.
class HelpAssistantPage extends StatefulWidget {
  /// Where the page was opened from, stored with each question.
  final String entryPoint;

  /// Put into the field, not sent: the rider reads it, edits it and sends.
  final String? initialQuestion;

  /// The screen the assistant was opened from: shown as a chip the rider can
  /// remove, and sent with each question until they do.
  final AssistantScreenContext? screen;

  /// The screen on top, for the side panel beside the shell: when it changes
  /// (another tab), the chip follows it for the next question and the
  /// conversation stays.
  final ValueListenable<AssistantScreenBuilder?>? followScreen;

  /// Shown as a side panel: a close button instead of back.
  final VoidCallback? onClose;

  /// The conversation to show and go on with; the one kept on this device by
  /// default.
  final HelpAssistantConversation? conversation;

  /// Test-only injection point.
  final HelpAssistantService? service;

  /// Test-only: replaces opening [SupportChatPage].
  final void Function(BuildContext context, String firstQuestion)? onContactSupport;

  /// Test-only: replaces opening a link from an answer.
  final ValueChanged<String>? onOpenUrl;

  /// Test-only: replaces going to a screen an answer links to.
  final ValueChanged<AssistantAppLink>? onOpenAppLink;

  /// Test-only: builds the service when none is given.
  @visibleForTesting
  static HelpAssistantService Function(String entryPoint, AssistantScreenContext? screen)? debugServiceFactory;

  /// Remembers that the rider closed the "AI answers can be wrong" banner.
  static const String disclaimerDismissedKey = 'help_assistant_disclaimer_dismissed';

  const HelpAssistantPage({
    super.key,
    this.entryPoint = 'help_center',
    this.initialQuestion,
    this.screen,
    this.followScreen,
    this.onClose,
    this.conversation,
    this.service,
    this.onContactSupport,
    this.onOpenUrl,
    this.onOpenAppLink,
  });

  @override
  State<HelpAssistantPage> createState() => _HelpAssistantPageState();
}

class _HelpAssistantPageState extends State<HelpAssistantPage> {
  late final HelpAssistantService _service =
      widget.service ??
      HelpAssistantPage.debugServiceFactory?.call(widget.entryPoint, widget.screen) ??
      HelpAssistantService(entryPoint: widget.entryPoint, screen: widget.screen);

  /// The screen sent with the next question; null once the rider removed it.
  late AssistantScreenContext? _screen = widget.screen;
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  /// Kept for a week, so the assistant opens on the conversation so far.
  late final HelpAssistantConversation _conversation = widget.conversation ?? HelpAssistantConversation.shared;
  List<HelpAssistantTurn> get _turns => _conversation.turns;
  Map<int, HelpAssistantAnswerFeedback> get _feedback => _conversation.feedback;
  bool get _sending => _conversation.sending;
  bool _failed = false;

  /// The server answered that the assistant is switched off: the question
  /// goes to Jonas instead.
  bool _switchedOff = false;

  /// On by default: with the log the assistant can see what's going on,
  /// like support does. The rider can switch it off before asking.
  bool _shareLog = true;

  late bool _showDisclaimer = !(core.settings.prefs.getBool(HelpAssistantPage.disclaimerDismissedKey) ?? false);

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuestion ?? '';
    if (widget.screen != null) _service.screen = widget.screen;
    _conversation.dropIfExpired();
    _service.conversationId = _conversation.id;
    _conversation.addListener(_onConversationChanged);
    if (_turns.isNotEmpty) _scrollToEnd();
    widget.followScreen?.addListener(_onScreenChanged);
    _service.prefetchDiagnostics();
  }

  /// Another screen came on top: it goes with the next question. Read after
  /// the frame, as screens come and go while the tree builds.
  void _onScreenChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final screen = AssistantScreenRegistry.read(widget.followScreen?.value);
      if (screen == null) return;
      setState(() => _screen = screen);
      _service.screen = screen;
    });
  }

  void _onConversationChanged() {
    if (mounted) setState(() {});
  }

  /// Starts over: the next question opens a new conversation.
  void _newChat() {
    _conversation.clear();
    _service.conversationId = _conversation.id;
    setState(() {
      _controller.clear();
      _failed = false;
    });
  }

  void _removeScreen() {
    setState(() => _screen = null);
    _service.screen = null;
  }

  @override
  void dispose() {
    widget.followScreen?.removeListener(_onScreenChanged);
    _conversation.removeListener(_onConversationChanged);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;
    final conversation = _conversation;
    final id = conversation.id;
    conversation.addTurn(HelpAssistantTurn.rider(text));
    conversation.sending = true;
    setState(() {
      _controller.clear();
      _failed = false;
    });
    conversation.changed();
    _scrollToEnd();
    // The answer goes into the conversation even when the assistant was
    // closed meanwhile; not into a new chat started meanwhile.
    bool stillOn() => conversation.id == id;
    try {
      final reply = await _service.ask(List.of(conversation.turns), shareDiagnostics: _shareLog);
      if (!stillOn()) return;
      final turnId = reply.turnId;
      if (turnId != null) conversation.feedback[conversation.turns.length] = HelpAssistantAnswerFeedback(turnId);
      conversation.addTurn(HelpAssistantTurn.assistant(reply.text));
      conversation.suggestSupport = reply.suggestSupport;
    } on HelpAssistantUnavailableException {
      core.helpAssistantAvailability.markUnavailable();
      if (!stillOn()) return;
      conversation.turns.removeLast();
      if (mounted) {
        setState(() {
          _controller.text = text;
          _switchedOff = true;
        });
      }
    } on HelpAssistantException {
      if (!stillOn()) return;
      // Drop the unanswered question so the conversation still alternates;
      // it goes back into the field for a retry.
      conversation.turns.removeLast();
      if (mounted) {
        setState(() {
          _controller.text = text;
          _failed = true;
        });
      }
    } finally {
      if (stillOn()) {
        conversation.sending = false;
        conversation.changed();
      }
      if (mounted) _scrollToEnd();
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _rate(HelpAssistantAnswerFeedback feedback, HelpAssistantRating rating) {
    if (feedback.rating == rating) return;
    setState(() {
      feedback.rating = rating;
      feedback.reasons.clear();
    });
    _conversation.changed();
    unawaited(_service.rate(feedback.turnId, rating));
    if (rating == HelpAssistantRating.down) _scrollToEnd();
  }

  void _toggleReason(HelpAssistantAnswerFeedback feedback, HelpAssistantReason reason) {
    setState(() {
      if (!feedback.reasons.remove(reason)) feedback.reasons.add(reason);
    });
    _conversation.changed();
    unawaited(_service.rate(feedback.turnId, HelpAssistantRating.down, reasons: Set.of(feedback.reasons)));
  }

  /// The assistant asked for a human, or the rider said the latest answer
  /// didn't help.
  bool get _offerSupport {
    if (_sending) return false;
    if (_switchedOff) return true;
    if (_turns.isEmpty) return false;
    final latest = _feedback[_turns.length - 1];
    return _conversation.suggestSupport || latest?.rating == HelpAssistantRating.down;
  }

  void _contactSupport() {
    if (!_conversation.escalated) {
      _conversation.escalated = true;
      _conversation.changed();
      unawaited(_service.reportEscalation());
    }
    // A question that was never answered (the send failed, the assistant is
    // switched off, or it is still being typed) is back in the field, not in
    // the conversation.
    final asked = _turns.where((t) => t.fromRider).firstOrNull?.text;
    final firstQuestion = asked ?? _controller.text.trim();
    final override = widget.onContactSupport;
    if (override != null) return override(context, firstQuestion);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SupportChatPage(
            initialText: firstQuestion,
            // The rider comes from the assistant; don't send them back.
            offerAssistant: false,
            diagnosticPreviewFuture: debugText(),
            telemetryBuilder: () async => TelemetrySnapshot.general(freetext: await debugText()),
          ),
        ),
      ),
    );
  }

  /// Shows the request and the log exactly as the next question sends them.
  /// The log can be switched on or off from the sheet, too.
  void _showWhatsSent(BuildContext context) {
    final request = _service
        .requestPreview(List.of(_turns))
        .then<Map<String, dynamic>?>(
          (v) => v,
          onError: (Object e, StackTrace s) async {
            await recordError(e, s, context: 'help assistant setup preview');
            return null;
          },
        );
    unawaited(
      openBottomSheet<void>(
        context: context,
        constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        builder: (c) => _WhatsSentSheet(
          request: request,
          loadLog: _service.diagnosticsPreview,
          shareLog: _shareLog,
          onShareLogChanged: (v) => setState(() => _shareLog = v),
          onClose: () => closeSheet(c),
        ),
      ),
    );
  }

  void _dismissDisclaimer() {
    setState(() => _showDisclaimer = false);
    unawaited(core.settings.prefs.setBool(HelpAssistantPage.disclaimerDismissedKey, true));
  }

  void _openUrl(String url) {
    final override = widget.onOpenUrl;
    if (override != null) return override(url);
    unawaited(
      launchUrlString(url, mode: LaunchMode.externalApplication).then<void>(
        (_) {},
        onError: (Object e, StackTrace s) => recordError(e, s, context: 'help assistant link'),
      ),
    );
  }

  /// A tab closes the assistant and switches the shell to it; a settings
  /// screen or an action opens above the assistant, so back returns to the
  /// answer.
  void _openAppLink(AssistantAppLink link) {
    final override = widget.onOpenAppLink;
    if (override != null) return override(link);
    if (link == AssistantAppLink.deviceSetup) {
      // The device the answer meant is the one waiting; none waiting (set up
      // meanwhile, or gone) leaves the Devices tab as the place to look.
      final device = core.connection.devices.where((d) => d.setupNeed != null).firstOrNull;
      if (device != null) {
        unawaited(device.openSetup(context));
        return;
      }
    }
    final section = switch (link) {
      AssistantAppLink.ride => AppSection.ride,
      AssistantAppLink.devices || AssistantAppLink.deviceSetup => AppSection.devices,
      AssistantAppLink.activity => AppSection.activity,
      AssistantAppLink.settings => AppSection.settings,
      _ => null,
    };
    if (section != null) {
      final shell = ShellController.active;
      Navigator.of(context).popUntil((route) => route.isFirst);
      shell?.select(section);
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          fullscreenDialog: link == AssistantAppLink.setupGuide,
          builder: (_) => switch (link) {
            AssistantAppLink.networkCheck => const NetworkTroubleshootingPage(),
            AssistantAppLink.clickV2Setup => const ClickV2OnboardingPage(),
            AssistantAppLink.planAccount => const PlanAccountPage(),
            AssistantAppLink.setupGuide => OnboardingPage(),
            _ => const TrainerConnectionSettingsPage(),
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.i18n;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      headers: [
        BkPageHeader(
          title: l10n.helpAssistantTitle,
          showBack: widget.onClose == null,
          // The side panel is narrow: no column to line up with.
          columnWidth: widget.onClose == null ? BkPageColumn.defaultMaxWidth : null,
          actions: [
            if (_turns.isNotEmpty && !_sending)
              BkIconButton.ghost(
                key: const ValueKey('help-assistant-new-chat'),
                icon: const Icon(LucideIcons.squarePen, size: 20),
                label: l10n.helpAssistantNewChat,
                onPressed: _newChat,
              ),
            if (widget.onClose case final onClose?)
              BkIconButton.ghost(
                key: const ValueKey('help-assistant-panel-close'),
                icon: const Icon(LucideIcons.x, size: 20),
                label: l10n.close,
                onPressed: onClose,
              ),
          ],
        ),
      ],
      // Wide windows: the chat keeps a readable column, like every page.
      child: BkPageColumn(
        child: Column(
          children: [
            if (_showDisclaimer) _DisclaimerBanner(onDismiss: _dismissDisclaimer),
            Expanded(
              // Not a lazy ListView: its estimated extent stops the scroll to
              // the end short of content that just appeared (the support button).
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_screen case final screen?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _ScreenChip(screen: screen, onRemove: _removeScreen),
                      ),
                    ChatBubble(
                      alignment: AxisAlignmentDirectional.start,
                      color: cs.secondary,
                      widthFactor: 0.85,
                      child: Text(_screen == null ? l10n.helpAssistantIntro : l10n.helpAssistantIntroScreen),
                    ),
                    if (_turns.isEmpty)
                      if (_screen == null ? null : assistantSuggestionsFor(l10n, _screen!.id) case final suggestions?)
                        _Suggestions(suggestions: suggestions, onAsk: (q) => unawaited(_send(q)))
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final q in [
                                l10n.helpAssistantExample1,
                                l10n.helpAssistantExample2,
                                l10n.helpAssistantExample3,
                              ])
                                Button(
                                  style: BkPillButton.shape(const ButtonStyle.secondary(size: ButtonSize.small)),
                                  onPressed: () => unawaited(_send(q)),
                                  child: Text(q),
                                ),
                            ],
                          ),
                        ),
                    for (final (i, turn) in _turns.indexed) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: ChatBubble(
                          alignment: turn.fromRider ? AxisAlignmentDirectional.end : AxisAlignmentDirectional.start,
                          // Opaque, so the tail doesn't show as a second flap.
                          color: turn.fromRider
                              ? Color.alphaBlend(cs.primary.withAlpha(38), cs.background)
                              : cs.secondary,
                          widthFactor: 0.85,
                          child: turn.fromRider
                              ? SelectableText(turn.text)
                              : AssistantMessageText(
                                  turn.text,
                                  onOpenUrl: _openUrl,
                                  onOpenAppLink: _openAppLink,
                                ),
                        ),
                      ),
                      if (!turn.fromRider)
                        if (assistantActions(turn.text) case final actions when actions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final (label, link) in actions)
                                  BkPillButton.secondary(
                                    key: ValueKey('help-assistant-action-${link.path}'),
                                    expand: false,
                                    trailing: const Icon(LucideIcons.chevronRight, size: 16),
                                    onPressed: () => _openAppLink(link),
                                    child: Text(label),
                                  ),
                              ],
                            ),
                          ),
                      if (_feedback[i] case final feedback?)
                        _AnswerFeedbackBar(
                          feedback: feedback,
                          onRate: (rating) => _rate(feedback, rating),
                          onToggleReason: (reason) => _toggleReason(feedback, reason),
                        ),
                    ],
                    if (_sending)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Align(alignment: Alignment.centerLeft, child: SmallProgressIndicator()),
                      ),
                    if (_failed && !_switchedOff)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(l10n.helpAssistantError).small.muted,
                      ),
                    // Always there, at the end of the conversation: a rider
                    // who'd rather talk to a person never has to argue with the
                    // assistant first. The bigger handoff below replaces it.
                    if (!_offerSupport)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: BkTouchTarget(
                            child: Button.ghost(
                              key: const ValueKey('help-assistant-ask-jonas'),
                              alignment: Alignment.center,
                              style: const ButtonStyle.ghost(size: ButtonSize.small),
                              onPressed: _contactSupport,
                              leading: Icon(LucideIcons.messageCircle, size: 15, color: bkAccentText(context)),
                              child: Text(
                                l10n.helpAssistantAskJonas,
                                style: context.typography.small.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: bkAccentText(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_offerSupport)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _switchedOff ? l10n.helpAssistantUnavailable : l10n.helpAssistantSupportHint,
                              key: _switchedOff ? const ValueKey('help-assistant-unavailable') : null,
                            ).small.muted,
                            const Gap(8),
                            BkPillButton(
                              key: const ValueKey('help-assistant-contact-support'),
                              leading: const Icon(LucideIcons.messageCircle, size: 16),
                              onPressed: _contactSupport,
                              child: Text(l10n.helpAssistantContactSupport),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('help-assistant-field'),
                          controller: _controller,
                          placeholder: Text(l10n.helpAssistantPlaceholder),
                          minLines: 1,
                          maxLines: 5,
                          maxLength: 2000,
                          keyboardType: TextInputType.multiline,
                          onSubmitted: (_) => unawaited(_send()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      BkIconButton.primary(
                        icon: _sending ? const SmallProgressIndicator() : const Icon(LucideIcons.send, size: 18),
                        label: l10n.a11ySendMessage,
                        onPressed: _sending ? null : () => unawaited(_send()),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Switch(
                        key: const ValueKey('help-assistant-share-log'),
                        value: _shareLog,
                        onChanged: (v) => setState(() => _shareLog = v),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l10n.helpAssistantShareLog).small,
                            // Inside the Scaffold: the sheet needs its DrawerOverlay.
                            Builder(
                              builder: (context) => Button.ghost(
                                key: const ValueKey('help-assistant-whats-sent'),
                                style: const ButtonStyle.ghost(density: ButtonDensity.compact),
                                onPressed: () => _showWhatsSent(context),
                                trailing: Icon(LucideIcons.chevronRight, size: 14, color: bkAccentText(context)),
                                child: Text(
                                  l10n.helpAssistantWhatsSent,
                                  style: context.typography.xSmall.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: bkAccentText(context),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "AI answers can be wrong" and what is sent where, above the chat until
/// the rider closes it — then for good, on this device.
class _DisclaimerBanner extends StatelessWidget {
  final VoidCallback onDismiss;

  const _DisclaimerBanner({required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('help-assistant-disclaimer'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(padding: EdgeInsets.only(top: 1), child: AssistantMark(size: 16)),
          const Gap(10),
          Expanded(child: Text(context.i18n.helpAssistantDisclaimer).xSmall.muted),
          BkIconButton(
            key: const ValueKey('help-assistant-disclaimer-close'),
            variance: ButtonVariance.ghost,
            size: ButtonSize.small,
            icon: const Icon(LucideIcons.x, size: 14),
            label: context.i18n.close,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

/// What a question sends, in plain words first: the setup and the chat
/// always, the log only when shared. The exact request is one tap away, so
/// nothing that leaves the device is hidden behind the summary.
class _WhatsSentSheet extends StatefulWidget {
  /// The next question's request body without the log, or null when it
  /// could not be built.
  final Future<Map<String, dynamic>?> request;
  final Future<String?> Function() loadLog;
  final bool shareLog;
  final ValueChanged<bool> onShareLogChanged;
  final VoidCallback onClose;

  const _WhatsSentSheet({
    required this.request,
    required this.loadLog,
    required this.shareLog,
    required this.onShareLogChanged,
    required this.onClose,
  });

  @override
  State<_WhatsSentSheet> createState() => _WhatsSentSheetState();
}

class _WhatsSentSheetState extends State<_WhatsSentSheet> {
  late bool _shareLog = widget.shareLog;
  late Future<String?>? _log = _shareLog ? widget.loadLog() : null;
  bool _showLog = false;
  bool _showRaw = false;

  void _setShareLog(bool value) {
    setState(() {
      _shareLog = value;
      _log = value ? widget.loadLog() : null;
      if (!value) _showLog = false;
    });
    widget.onShareLogChanged(value);
  }

  static String _platformName(Object? platform) => switch (platform) {
    'android' => 'Android',
    'ios' => 'iOS',
    'macos' => 'macOS',
    'windows' => 'Windows',
    'linux' => 'Linux',
    'web' => 'Web',
    final String other => other,
    _ => '',
  };

  /// Exactly what is sent, in Geist Mono on the fill tone, inside its
  /// section's card. Log lines keep their shape and scroll sideways.
  Widget _payload(BuildContext context, String text, {Key? key}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(12)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(12),
          child: SelectableText(
            text,
            style: context.typography.xSmall
                .merge(context.typography.mono)
                .copyWith(color: cs.mutedForeground, height: 1.5),
          ),
        ),
      ),
    );
  }

  /// An accent row that opens or closes the payload under it.
  Widget _disclosureRow(
    BuildContext context, {
    Key? key,
    required bool open,
    required String label,
    required VoidCallback onTap,
  }) {
    final accent = bkAccentText(context);
    return BkGroupedRow(
      key: key,
      title: label,
      titleColor: accent,
      trailing: Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 16, color: accent),
      onPressed: onTap,
    );
  }

  List<Widget> _setupRows(BuildContext context, Map<String, dynamic> setup) {
    final l = context.i18n;
    String list(Object? v) => v is List && v.isNotEmpty ? v.join(', ') : l.supportDiagNone;
    Widget row(String title, String value) => BkGroupedRow(title: title, trailing: Text(value));
    final devices = setup['devices'];
    return [
      row(l.supportDiagPlatform, _platformName(setup['platform'])),
      if (setup['app_version'] case final String v) row(l.supportDiagAppVersion, v),
      row(l.diagTrainerApp, setup['trainer_app'] as String? ?? l.supportDiagNone),
      BkGroupedRow(title: l.supportDiagConnections, subtitle: list(setup['connection_methods'])),
      BkGroupedRow(title: l.supportDiagDevices, subtitle: list(devices)),
      // Only what is sent: whether Pro is active, nothing about other plans.
      row('Pro', setup['is_pro'] == true ? l.yes : l.no),
      if (setup['screen'] case {'name': final String name, 'details': final List details})
        BkGroupedRow(
          key: const ValueKey('help-assistant-whats-sent-screen'),
          title: l.helpAssistantSentScreen,
          subtitle: [name, ...details].join(', '),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = context.i18n;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: Column(
          key: const ValueKey('help-assistant-whats-sent-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      l.helpAssistantSentTitle,
                      style: context.typography.xLarge.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3),
                    ),
                  ),
                  const Gap(4),
                  Text(l.helpAssistantSentFooter, style: context.typography.small.copyWith(color: cs.mutedForeground)),
                  Button.text(
                    style: const ButtonStyle.text(density: ButtonDensity.compact),
                    onPressed: () => launchUrlString('https://bikecontrol.app/privacy-policy'),
                    child: Text(l.privacyPolicy).small.muted.underline,
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: FutureBuilder(
                  future: widget.request,
                  builder: (context, requestSnap) {
                    final request = requestSnap.data;
                    final setup = request?['context'];
                    final loading = requestSnap.connectionState != ConnectionState.done;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        BkGroupedSection(
                          header: l.helpAssistantSentSetup,
                          footer: l.helpAssistantSentSetupHint,
                          children: [
                            if (loading)
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: Align(alignment: Alignment.centerLeft, child: SmallProgressIndicator()),
                              )
                            else if (setup is! Map<String, dynamic>)
                              BkGroupedRow(title: l.unknown)
                            else
                              ..._setupRows(context, setup),
                          ],
                        ),
                        if (request != null) ...[
                          const Gap(24),
                          BkGroupedSection(
                            header: l.helpAssistantSentChat,
                            footer: l.helpAssistantSentChatHint,
                            children: [
                              _disclosureRow(
                                context,
                                key: const ValueKey('help-assistant-whats-sent-show-raw'),
                                open: _showRaw,
                                label: _showRaw ? l.helpAssistantSentHideRaw : l.helpAssistantSentShowRaw,
                                onTap: () => setState(() => _showRaw = !_showRaw),
                              ),
                              if (_showRaw) _payload(context, const JsonEncoder.withIndent('  ').convert(request)),
                            ],
                          ),
                        ],
                        const Gap(24),
                        BkGroupedSection(
                          header: l.helpAssistantSentLog,
                          children: [
                            BkGroupedRow(
                              title: l.helpAssistantShareLog,
                              subtitle: _logSubtitle(context),
                              trailing: Switch(
                                key: const ValueKey('help-assistant-whats-sent-share-log'),
                                value: _shareLog,
                                onChanged: _setShareLog,
                              ),
                            ),
                            if (_shareLog)
                              _disclosureRow(
                                context,
                                key: const ValueKey('help-assistant-whats-sent-show-log'),
                                open: _showLog,
                                label: _showLog ? l.helpAssistantSentLogHide : l.helpAssistantSentLogShow,
                                onTap: () => setState(() => _showLog = !_showLog),
                              ),
                            if (_shareLog && _showLog)
                              FutureBuilder(
                                future: _log,
                                builder: (context, snap) => snap.connectionState != ConnectionState.done
                                    ? const Padding(
                                        padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                                        child: Align(alignment: Alignment.centerLeft, child: SmallProgressIndicator()),
                                      )
                                    : _payload(context, snap.data ?? ''),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const Gap(12),
            BkPillButton.secondary(onPressed: widget.onClose, child: Text(l.done)),
          ],
        ),
      ),
    );
  }

  String _logSubtitle(BuildContext context) {
    final l = context.i18n;
    return _shareLog ? l.helpAssistantSentLogPrivacy : l.helpAssistantSentLogOff;
  }
}

/// Thumbs up/down under an answer. A thumbs down opens optional reasons; any
/// rating is acknowledged in place.
class _AnswerFeedbackBar extends StatelessWidget {
  final HelpAssistantAnswerFeedback feedback;
  final ValueChanged<HelpAssistantRating> onRate;
  final ValueChanged<HelpAssistantReason> onToggleReason;

  const _AnswerFeedbackBar({required this.feedback, required this.onRate, required this.onToggleReason});

  @override
  Widget build(BuildContext context) {
    final l10n = context.i18n;
    final rating = feedback.rating;
    Widget thumb(HelpAssistantRating value, IconData icon, String label) {
      final selected = rating == value;
      return BkIconButton(
        key: ValueKey('help-assistant-rate-${value.name}-${feedback.turnId}'),
        variance: selected ? ButtonVariance.secondary : ButtonVariance.ghost,
        size: ButtonSize.small,
        icon: Icon(icon, size: 16, color: selected ? bkAccentText(context) : null),
        label: label,
        onPressed: () => onRate(value),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              thumb(HelpAssistantRating.up, LucideIcons.thumbsUp, l10n.helpAssistantRateUp),
              thumb(HelpAssistantRating.down, LucideIcons.thumbsDown, l10n.helpAssistantRateDown),
              if (rating != null) ...[
                const Gap(8),
                Flexible(child: Text(l10n.helpAssistantFeedbackThanks).xSmall.muted),
              ],
            ],
          ),
          if (rating == HelpAssistantRating.down) ...[
            const Gap(8),
            Text(l10n.helpAssistantFeedbackReasonsTitle).xSmall.muted,
            const Gap(6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (reason, label) in [
                  (HelpAssistantReason.wrong, l10n.helpAssistantReasonWrong),
                  (HelpAssistantReason.unclear, l10n.helpAssistantReasonUnclear),
                  (HelpAssistantReason.notSolved, l10n.helpAssistantReasonNotSolved),
                  (HelpAssistantReason.tooLong, l10n.helpAssistantReasonTooLong),
                ])
                  _ReasonChip(
                    label: label,
                    selected: feedback.reasons.contains(reason),
                    onPressed: () => onToggleReason(reason),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Selected is brand blue, unselected the neutral fill (tone, not outline,
/// per DESIGN.md); no check icon, so picking a
/// reason never changes a chip's width and re-wraps the row.
class _ReasonChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const _ReasonChip({required this.label, required this.selected, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: Button(
        style: BkPillButton.shape(
          selected
              ? const ButtonStyle.primary(size: ButtonSize.small)
              : const ButtonStyle.secondary(size: ButtonSize.small),
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }
}

/// The screen the assistant was opened from, at the top of the conversation:
/// its name, what it showed under it, and an × that stops sending it.
class _ScreenChip extends StatelessWidget {
  final AssistantScreenContext screen;
  final VoidCallback onRemove;

  const _ScreenChip({required this.screen, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('help-assistant-screen-chip'),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: BoxDecoration(
        color: cs.card,
        border: Border.all(color: cs.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.monitor, size: 16, color: bkAccentText(context)),
          const Gap(8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(screen.name, maxLines: 1, overflow: TextOverflow.ellipsis).small,
                if (screen.details.isNotEmpty)
                  Text(
                    screen.details.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ).xSmall.muted,
              ],
            ),
          ),
          BkIconButton.ghost(
            key: const ValueKey('help-assistant-screen-chip-remove'),
            size: ButtonSize.small,
            icon: const Icon(LucideIcons.x, size: 14),
            label: context.i18n.helpAssistantScreenRemove,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// The questions that fit the screen the assistant was opened from, as
/// outlined rows under a section label; a tap asks one.
class _Suggestions extends StatelessWidget {
  final List<String> suggestions;
  final ValueChanged<String> onAsk;

  const _Suggestions({required this.suggestions, required this.onAsk});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BkGroupedHeader(context.i18n.helpAssistantSuggested),
          const Gap(8),
          for (final q in suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Button(
                style: const ButtonStyle.outline().withBorderRadius(borderRadius: BorderRadius.circular(10)),
                alignment: AlignmentDirectional.centerStart,
                onPressed: () => onAsk(q),
                trailing: Icon(LucideIcons.chevronRight, size: 16, color: cs.mutedForeground),
                child: Text(q).small,
              ),
            ),
        ],
      ),
    );
  }
}
