import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show SelectionArea;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// A screen inside BikeControl the assistant may link to, written in an
/// answer as `[Devices](bikecontrol://app/devices)`. Only these: the app sends
/// the set as `app_links`, the server prompt offers no others, and any other
/// app link renders as plain text.
enum AssistantAppLink {
  ride('ride'),
  devices('devices'),
  activity('activity'),
  settings('settings'),
  trainerConnection('trainer-connection'),
  networkCheck('network-check', isAction: true),

  /// The setup or unlock a connected device is waiting for: the Click V2's
  /// unlock-mode choice, a Zwift unlock, SRAM or Di2 setup.
  deviceSetup('device-setup', isAction: true),

  /// The Click V2 explainer, where its unlock mode is chosen again.
  clickV2Setup('click-v2-setup', isAction: true),
  planAccount('plan-account', isAction: true),
  setupGuide('setup-guide', isAction: true);

  const AssistantAppLink(this.path, {this.isAction = false});

  final String path;

  /// Does something rather than only showing a tab, so the answer also offers
  /// it as a button under the text.
  final bool isAction;

  static const String prefix = 'bikecontrol://app/';

  static AssistantAppLink? parse(String url) {
    if (!url.startsWith(prefix)) return null;
    final path = url.substring(prefix.length).replaceAll(RegExp(r'/+$'), '');
    for (final link in values) {
      if (link.path == path) return link;
    }
    return null;
  }
}

/// The actions an answer links to, each once and in the order they come, with
/// the label the answer gave the first link to it.
List<(String, AssistantAppLink)> assistantActions(String text) {
  final actions = <(String, AssistantAppLink)>[];
  for (final block in parseAssistantMessage(text)) {
    for (final span in block.spans) {
      final link = span.url == null ? null : AssistantAppLink.parse(span.url!);
      if (link == null || !link.isAction || actions.any((a) => a.$2 == link)) continue;
      actions.add((span.text.trim(), link));
    }
  }
  return actions;
}

/// One piece of a line: plain, bold, or a link to [url].
@immutable
class AssistantSpan {
  const AssistantSpan(this.text, {this.bold = false, this.url});

  final String text;
  final bool bold;
  final String? url;

  @override
  bool operator ==(Object other) =>
      other is AssistantSpan && other.text == text && other.bold == bold && other.url == url;

  @override
  int get hashCode => Object.hash(text, bold, url);

  @override
  String toString() => 'AssistantSpan($text${bold ? ', bold' : ''}${url != null ? ', $url' : ''})';
}

enum AssistantBlockKind { paragraph, numbered, bullet }

/// A paragraph, or one list item with its [marker] ("1." or "•").
@immutable
class AssistantBlock {
  const AssistantBlock(this.kind, this.spans, {this.marker});

  final AssistantBlockKind kind;
  final List<AssistantSpan> spans;
  final String? marker;

  /// Starts a new group (a gap above it) rather than following the item
  /// before it in the same list.
  bool startsGroup(AssistantBlock? previous) =>
      previous == null || kind == AssistantBlockKind.paragraph || previous.kind != kind;
}

final _numbered = RegExp(r'^\s*(\d{1,2})[.)]\s+(.*)$');
final _bullet = RegExp(r'^\s*[-*•]\s+(.*)$');
final _heading = RegExp(r'^\s*#{1,6}\s+');

/// The light Markdown the assistant writes: paragraphs separated by blank
/// lines, numbered and bulleted lists, **bold**, [label](url) links and bare
/// URLs. Headings are read as bold paragraphs; anything else stays text.
List<AssistantBlock> parseAssistantMessage(String text) {
  final blocks = <AssistantBlock>[];
  final paragraph = <String>[];
  void flush() {
    if (paragraph.isEmpty) return;
    blocks.add(AssistantBlock(AssistantBlockKind.paragraph, parseAssistantInline(paragraph.join('\n'))));
    paragraph.clear();
  }

  for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    if (_numbered.firstMatch(line) case final m?) {
      flush();
      blocks.add(AssistantBlock(AssistantBlockKind.numbered, parseAssistantInline(m[2]!), marker: '${m[1]}.'));
    } else if (_bullet.firstMatch(line) case final m?) {
      flush();
      blocks.add(AssistantBlock(AssistantBlockKind.bullet, parseAssistantInline(m[1]!), marker: '•'));
    } else if (_heading.hasMatch(line)) {
      flush();
      blocks.add(
        AssistantBlock(AssistantBlockKind.paragraph, [
          for (final s in parseAssistantInline(line.replaceFirst(_heading, '')))
            AssistantSpan(s.text, bold: true, url: s.url),
        ]),
      );
    } else {
      paragraph.add(line.trim());
    }
  }
  flush();
  return blocks;
}

final _inline = RegExp(r'\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)\s]+)\)|(https?://[^\s<>()]+)');

/// Punctuation that ends a sentence rather than the URL before it.
final _trailingPunctuation = RegExp(r'[.,;:!?"\x27]+$');

List<AssistantSpan> parseAssistantInline(String text, {bool bold = false}) {
  final spans = <AssistantSpan>[];
  var at = 0;
  void plain(String s) {
    if (s.isNotEmpty) spans.add(AssistantSpan(s, bold: bold));
  }

  for (final m in _inline.allMatches(text)) {
    plain(text.substring(at, m.start));
    at = m.end;
    if (m[1] case final inner?) {
      spans.addAll(parseAssistantInline(inner, bold: true));
    } else if (m[2] case final label?) {
      final url = m[3]!;
      // A web page, or one of the app's own screens: any other
      // `bikecontrol://` link would reach the app's deep-link handler.
      final safe = url.startsWith('https://') || url.startsWith('http://') || AssistantAppLink.parse(url) != null;
      spans.add(AssistantSpan(label, bold: bold, url: safe ? url : null));
    } else {
      var url = m[4]!;
      final trailing = _trailingPunctuation.firstMatch(url)?[0] ?? '';
      url = url.substring(0, url.length - trailing.length);
      spans.add(AssistantSpan(url, bold: bold, url: url));
      plain(trailing);
    }
  }
  plain(text.substring(at));
  return spans;
}

/// An assistant answer, laid out: short paragraphs, lists with hanging
/// markers, bold UI names, and links in the accent colour that open in the
/// browser — or, for `bikecontrol://app/…`, the screen in the app.
class AssistantMessageText extends StatefulWidget {
  const AssistantMessageText(this.text, {super.key, required this.onOpenUrl, required this.onOpenAppLink});

  final String text;
  final ValueChanged<String> onOpenUrl;
  final ValueChanged<AssistantAppLink> onOpenAppLink;

  @override
  State<AssistantMessageText> createState() => _AssistantMessageTextState();
}

class _AssistantMessageTextState extends State<AssistantMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _open(String url) {
    final app = AssistantAppLink.parse(url);
    if (app != null) {
      widget.onOpenAppLink(app);
    } else {
      widget.onOpenUrl(url);
    }
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final cs = Theme.of(context).colorScheme;
    final base = context.typography.small.copyWith(color: cs.foreground, height: 1.45);
    final accent = bkAccentText(context);
    final blocks = parseAssistantMessage(widget.text);

    InlineSpan span(AssistantSpan s) {
      final style = s.bold ? const TextStyle(fontWeight: FontWeight.w600) : null;
      final url = s.url;
      if (url == null) return TextSpan(text: s.text, style: style);
      final recognizer = TapGestureRecognizer()..onTap = () => _open(url);
      _recognizers.add(recognizer);
      return TextSpan(
        text: s.text,
        recognizer: recognizer,
        mouseCursor: SystemMouseCursors.click,
        style: (style ?? const TextStyle()).copyWith(
          color: accent,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
          decorationColor: accent.withValues(alpha: 0.45),
        ),
      );
    }

    Widget rich(List<AssistantSpan> spans) =>
        Text.rich(TextSpan(style: base, children: [for (final s in spans) span(s)]));

    final children = <Widget>[];
    AssistantBlock? previous;
    for (final block in blocks) {
      if (previous != null) children.add(SizedBox(height: block.startsGroup(previous) ? 10 : 6));
      children.add(switch (block.kind) {
        AssistantBlockKind.paragraph => rich(block.spans),
        _ => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: block.kind == AssistantBlockKind.numbered ? 22 : 16,
              child: Text(
                block.marker!,
                style: base.copyWith(
                  fontWeight: FontWeight.w600,
                  color: block.kind == AssistantBlockKind.numbered ? accent : cs.mutedForeground,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(child: rich(block.spans)),
          ],
        ),
      });
      previous = block;
    }
    return SelectionArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
