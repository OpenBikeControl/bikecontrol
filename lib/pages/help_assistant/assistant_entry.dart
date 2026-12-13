import 'dart:async';

import 'package:bike_control/pages/help_assistant/assistant_mark.dart';
import 'package:bike_control/pages/help_assistant/help_assistant_page.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Tells the help assistant which screen [child] is, for as long as it is
/// mounted: the screen on top while it is (a page pushed later goes above
/// it), the one below again once it is gone. Its [BkPageHeader] carries the
/// assistant button.
///
/// [screen] is read when the assistant opens, so its details are what the
/// page shows at that moment.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, required this.screen, required this.child, this.registry});

  final AssistantScreenContext Function(BuildContext context) screen;
  final Widget child;

  /// Test seam; the app's registry by default.
  final AssistantScreenRegistry? registry;

  /// The screen [context] sits on, or null outside one.
  static AssistantScreenBuilder? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AssistantScreenScope>()?.builder;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final AssistantScreenRegistry _registry = widget.registry ?? core.assistantScreens;
  late final Object _token;

  AssistantScreenContext _read() => widget.screen(context);

  @override
  void initState() {
    super.initState();
    _token = _registry.push(_read);
  }

  @override
  void dispose() {
    _registry.remove(_token);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _AssistantScreenScope(builder: _read, child: widget.child);
}

class _AssistantScreenScope extends InheritedWidget {
  const _AssistantScreenScope({required this.builder, required super.child});

  final AssistantScreenBuilder builder;

  @override
  bool updateShouldNotify(_AssistantScreenScope oldWidget) => false;
}

/// Opens the help assistant on [screen] as a page of its own.
Future<void> openAssistantOn(BuildContext context, AssistantScreenContext? screen) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HelpAssistantPage(entryPoint: screen?.entryPoint ?? 'help_center', screen: screen),
      ),
    );

/// The assistant's mark on its tinted tile — the face of every "ask the
/// assistant" entry beside a screen's title.
class AssistantTile extends StatelessWidget {
  const AssistantTile({super.key, this.size = 30, this.markSize = 17});

  final double size;
  final double markSize;

  @override
  Widget build(BuildContext context) {
    final (:start, :end, light: _) = bkAssistantGradient(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [start.withValues(alpha: 0.16), end.withValues(alpha: 0.16)],
        ),
        border: Border.all(color: end.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: AssistantMark(size: markSize),
    );
  }
}

/// "Ask the assistant" beside a screen's title: opens the assistant with the
/// screen it sits on ([screen], else the enclosing [AssistantScreen], else
/// the screen on top). Hidden while the assistant is switched off.
class AssistantButton extends StatelessWidget {
  const AssistantButton({super.key, this.screen});

  final AssistantScreenBuilder? screen;

  @override
  Widget build(BuildContext context) {
    final builder = screen ?? AssistantScreen.maybeOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: core.helpAssistantAvailability.available,
      builder: (context, available, _) {
        if (!available) return const SizedBox.shrink();
        return BkIconButton.ghost(
          key: const ValueKey('assistant-button'),
          icon: const AssistantTile(),
          label: context.i18n.helpAssistantEntryTitle,
          onPressed: () {
            final snapshot = AssistantScreenRegistry.read(builder ?? core.assistantScreens.current.value);
            unawaited(openAssistantOn(context, snapshot));
          },
        );
      },
    );
  }
}
