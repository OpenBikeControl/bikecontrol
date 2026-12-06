import 'dart:async';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/pages/help_assistant/assistant_mark.dart';
import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:bike_control/pages/network_troubleshooting_page.dart';
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/pages/support_chat/support_chat_page.dart';
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/services/telemetry_snapshot.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/menu.dart' show debugText;
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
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

  /// Test-only injection point.
  final HelpAssistantService? service;

  /// Test-only: replaces opening [SupportChatPage].
  final void Function(BuildContext context, String firstQuestion)? onContactSupport;

  /// Test-only: replaces opening a link from an answer.
  final ValueChanged<String>? onOpenUrl;

  /// Test-only: replaces going to a screen an answer links to.
  final ValueChanged<AssistantAppLink>? onOpenAppLink;

  /// Remembers that the rider closed the "AI answers can be wrong" banner.
  static const String disclaimerDismissedKey = 'help_assistant_disclaimer_dismissed';

  const HelpAssistantPage({
    super.key,
    this.entryPoint = 'help_center',
    this.initialQuestion,
    this.service,
    this.onContactSupport,
    this.onOpenUrl,
    this.onOpenAppLink,
  });

  @override
  State<HelpAssistantPage> createState() => _HelpAssistantPageState();
}

/// The rider's verdict on one stored answer.
class _AnswerFeedback {
  final String turnId;
  HelpAssistantRating? rating;
  final Set<HelpAssistantReason> reasons = {};

  _AnswerFeedback(this.turnId);
}

class _HelpAssistantPageState extends State<HelpAssistantPage> {
  late final HelpAssistantService _service = widget.service ?? HelpAssistantService(entryPoint: widget.entryPoint);
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<HelpAssistantTurn> _turns = [];
  bool _sending = false;
  bool _failed = false;

  /// The server answered that the assistant is switched off: the question
  /// goes to Jonas instead.
  bool _switchedOff = false;
  bool _suggestSupport = false;
  bool _escalated = false;

  /// Keyed by the answer's index in [_turns]; answers the server didn't
  /// store have none and can't be rated.
  final Map<int, _AnswerFeedback> _feedback = {};

  /// On by default: with the log the assistant can see what's going on,
  /// like support does. The rider can switch it off before asking.
  bool _shareLog = true;

  late bool _showDisclaimer = !(core.settings.prefs.getBool(HelpAssistantPage.disclaimerDismissedKey) ?? false);

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuestion ?? '';
    _service.prefetchDiagnostics();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _turns.add(HelpAssistantTurn.rider(text));
      _controller.clear();
      _sending = true;
      _failed = false;
    });
    _scrollToEnd();
    try {
      final reply = await _service.ask(List.of(_turns), shareDiagnostics: _shareLog);
      if (!mounted) return;
      setState(() {
        final turnId = reply.turnId;
        if (turnId != null) _feedback[_turns.length] = _AnswerFeedback(turnId);
        _turns.add(HelpAssistantTurn.assistant(reply.text));
        _suggestSupport = reply.suggestSupport;
      });
    } on HelpAssistantUnavailableException {
      core.helpAssistantAvailability.markUnavailable();
      if (!mounted) return;
      setState(() {
        _turns.removeLast();
        _controller.text = text;
        _switchedOff = true;
      });
    } on HelpAssistantException {
      if (!mounted) return;
      // Drop the unanswered question so the conversation still alternates;
      // it goes back into the field for a retry.
      setState(() {
        _turns.removeLast();
        _controller.text = text;
        _failed = true;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToEnd();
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

  void _rate(_AnswerFeedback feedback, HelpAssistantRating rating) {
    if (feedback.rating == rating) return;
    setState(() {
      feedback.rating = rating;
      feedback.reasons.clear();
    });
    unawaited(_service.rate(feedback.turnId, rating));
    if (rating == HelpAssistantRating.down) _scrollToEnd();
  }

  void _toggleReason(_AnswerFeedback feedback, HelpAssistantReason reason) {
    setState(() {
      if (!feedback.reasons.remove(reason)) feedback.reasons.add(reason);
    });
    unawaited(_service.rate(feedback.turnId, HelpAssistantRating.down, reasons: Set.of(feedback.reasons)));
  }

  /// The assistant asked for a human, or the rider said the latest answer
  /// didn't help.
  bool get _offerSupport {
    if (_sending) return false;
    if (_switchedOff) return true;
    if (_turns.isEmpty) return false;
    final latest = _feedback[_turns.length - 1];
    return _suggestSupport || latest?.rating == HelpAssistantRating.down;
  }

  void _contactSupport() {
    if (!_escalated) {
      _escalated = true;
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
  /// screen opens above the assistant, so back returns to the answer.
  void _openAppLink(AssistantAppLink link) {
    final override = widget.onOpenAppLink;
    if (override != null) return override(link);
    final section = switch (link) {
      AssistantAppLink.ride => AppSection.ride,
      AssistantAppLink.devices => AppSection.devices,
      AssistantAppLink.activity => AppSection.activity,
      AssistantAppLink.settings => AppSection.settings,
      AssistantAppLink.trainerConnection || AssistantAppLink.networkCheck => null,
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
          builder: (_) => link == AssistantAppLink.networkCheck
              ? const NetworkTroubleshootingPage()
              : const TrainerConnectionSettingsPage(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.i18n;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      headers: [BkPageHeader(title: l10n.helpAssistantTitle)],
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
                    ChatBubble(
                      alignment: AxisAlignmentDirectional.start,
                      color: cs.secondary,
                      widthFactor: 0.85,
                      child: Text(l10n.helpAssistantIntro),
                    ),
                    if (_turns.isEmpty)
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
                      const SizedBox(width: 8),
                      Expanded(child: Text(l10n.helpAssistantShareLog).small),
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

/// Thumbs up/down under an answer. A thumbs down opens optional reasons; any
/// rating is acknowledged in place.
class _AnswerFeedbackBar extends StatelessWidget {
  final _AnswerFeedback feedback;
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
