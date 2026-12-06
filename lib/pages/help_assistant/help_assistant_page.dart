import 'dart:async';

import 'package:bike_control/pages/support_chat/support_chat_page.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/services/telemetry_snapshot.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/menu.dart' show debugText;
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// A chat with the AI help assistant. Answers come from the `help-assistant`
/// edge function; when it suggests human support, a button hands the rider
/// over to the support chat with their first question prefilled.
class HelpAssistantPage extends StatefulWidget {
  /// Test-only injection point.
  final HelpAssistantService? service;

  /// Test-only: replaces opening [SupportChatPage].
  final void Function(BuildContext context, String firstQuestion)? onContactSupport;

  const HelpAssistantPage({super.key, this.service, this.onContactSupport});

  @override
  State<HelpAssistantPage> createState() => _HelpAssistantPageState();
}

class _HelpAssistantPageState extends State<HelpAssistantPage> {
  late final HelpAssistantService _service = widget.service ?? HelpAssistantService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<HelpAssistantTurn> _turns = [];
  bool _sending = false;
  bool _failed = false;
  bool _suggestSupport = false;

  /// On by default: with the log the assistant can see what's going on,
  /// like support does. The rider can switch it off before asking.
  bool _shareLog = true;

  @override
  void initState() {
    super.initState();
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
        _turns.add(HelpAssistantTurn.assistant(reply.text));
        _suggestSupport = reply.suggestSupport;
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

  void _contactSupport() {
    final firstQuestion = _turns.firstWhere((t) => t.fromRider, orElse: () => const HelpAssistantTurn.rider('')).text;
    final override = widget.onContactSupport;
    if (override != null) return override(context, firstQuestion);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SupportChatPage(
            initialText: firstQuestion,
            diagnosticPreviewFuture: debugText(),
            telemetryBuilder: () async => TelemetrySnapshot.general(freetext: await debugText()),
          ),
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
      child: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(16),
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
                          Button.outline(onPressed: () => unawaited(_send(q)), child: Text(q).small),
                      ],
                    ),
                  ),
                for (final turn in _turns)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: ChatBubble(
                      alignment: turn.fromRider ? AxisAlignmentDirectional.end : AxisAlignmentDirectional.start,
                      color: turn.fromRider ? cs.primary.withAlpha(38) : cs.secondary,
                      widthFactor: 0.85,
                      child: SelectableText(turn.text),
                    ),
                  ),
                if (_sending)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Align(alignment: Alignment.centerLeft, child: SmallProgressIndicator()),
                  ),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(l10n.helpAssistantError).small.muted,
                  ),
                if (_suggestSupport && !_sending)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Button.primary(
                        key: const ValueKey('help-assistant-contact-support'),
                        leading: const Icon(LucideIcons.messageCircle, size: 16),
                        onPressed: _contactSupport,
                        child: Text(l10n.helpCenterReportTitle),
                      ),
                    ),
                  ),
              ],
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
                const SizedBox(height: 6),
                Text(l10n.helpAssistantDisclaimer).xSmall.muted,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
