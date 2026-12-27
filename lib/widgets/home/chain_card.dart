import 'package:bike_control/pages/home/chain_state.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/home/ampel.dart';
import 'package:bike_control/widgets/home/chain_highlight.dart';
import 'package:bike_control/widgets/home/chain_labels.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// One link of the setup chain.
///
/// Every card in the chain has the same three parts, so the rider learns the
/// shape once: an Ampel that says how this link is doing, an `Edit` in the same
/// place on every card, and a tick-off checklist whose next action carries its
/// own instructions. Instructions sit next to the thing they are about — the
/// rider never leaves the card to find out what is missing.
class ChainCard extends StatefulWidget {
  const ChainCard({
    super.key,
    required this.link,
    required this.tile,
    required this.title,
    required this.statusLabel,
    this.statusBadges = const [],
    this.subtitle,
    this.appName,
    this.editLabel,
    this.onEdit,
    this.onInstructions,
    this.instructionsLabel,
    this.onSecondaryAction,
    this.secondaryActionLabel,
    this.body,
    this.onTap,
    this.footer,
    this.highlight,
  });

  final ChainLink link;

  /// The card's visual identity — a device icon or the trainer app's logo.
  final Widget tile;

  final String title;
  final String statusLabel;

  /// Inline warning glyphs beside the status — see [StatusLine.badges].
  final List<Widget> statusBadges;

  /// A quiet line under the status — the Sensors card's "with Assioma DUO",
  /// naming what the title left out. Null or empty renders nothing.
  final String? subtitle;

  /// Used to fill "{app} is connected" style step wording.
  final String? appName;

  final String? editLabel;
  final VoidCallback? onEdit;

  /// Opens the guide for the active step. Only the active step offers it, so
  /// the card has exactly one next thing to do — [onSecondaryAction] is the
  /// other answer to that same thing, never a second thing.
  final VoidCallback? onInstructions;
  final String? instructionsLabel;

  /// A second answer to the active step, beside [onInstructions] — "Not now"
  /// on the gear overlay. Only for a required step that is really an offer:
  /// without a way to say no, "required" reads as "demanded". Rendered only
  /// when both the callback and [secondaryActionLabel] are given.
  final VoidCallback? onSecondaryAction;
  final String? secondaryActionLabel;

  /// Extra content between the header and the checklist — the controller
  /// contour, for instance.
  final Widget? body;

  /// Opens this link's own page. The whole card carries it, not just [onEdit]:
  /// a card that is entirely about one device should behave like the row it
  /// looks like. Buttons inside the card still win the tap they sit under.
  final VoidCallback? onTap;

  /// A strip along the card's bottom edge, below everything else and behind
  /// its own divider — the "No smart trainer? Use sensors only" offer on an
  /// empty trainer slot. Rendered inside the card's clip, so a full-width
  /// wash on it still takes the card's rounded corners.
  final Widget? footer;

  /// Makes the card jump out once every time its value changes — see
  /// [ChainHighlightController], which the page owns. Null for a card nothing
  /// ever points at.
  final ValueListenable<int>? highlight;

  @override
  State<ChainCard> createState() => _ChainCardState();
}

/// Long enough to read as a movement, short enough not to hold the rider up.
const Duration _statusChangeDuration = Duration(milliseconds: 260);

/// One left edge for every step in a card's checklist, so the column reads as a
/// column however many steps are outstanding.
const double _rowInset = 14;

/// The tick circle, so a test can assert the steps share a left edge.
const Key stepTickKey = ValueKey('chain-step-tick');

/// Carried by the accent border a card draws while its highlight runs, so a
/// test can tell which cards are highlighted without reading animation values.
Key chainCardHighlightKey(String linkId) => ValueKey('chain-card-highlight-$linkId');

/// The footer strip's wrapper, when a card has one — see [ChainCard.footer].
const Key chainCardFooterKey = ValueKey('chain-card-footer');

/// The line under the status, when a card has one — see [ChainCard.subtitle].
const Key chainCardSubtitleKey = ValueKey('chain-card-subtitle');

/// A one-line offer along a card's bottom edge: a muted question on the left,
/// the action in brand colour on the right, the whole strip tappable.
///
/// Same bones as the trial card's "Already bought it? Restore purchases" row,
/// which is the strip a rider has already learnt to read this way.
class ChainCardFooterRow extends StatelessWidget {
  const ChainCardFooterRow({super.key, required this.question, required this.action, required this.onPressed});

  final String question;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: BkTouchTarget(
        child: Button.ghost(
          alignment: Alignment.centerLeft,
          style: ButtonStyle.ghost()
              .withPadding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10))
              .withBorderRadius(borderRadius: BorderRadius.zero)
              .withBackgroundColor(color: theme.colorScheme.muted.withAlpha(110), hoverColor: bkCardHover(context)),
          onPressed: onPressed,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                question,
                style: context.typography.xSmall.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
              Text(
                action,
                style: context.typography.xSmall.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const double _leadingSize = 17;
const double _leadingGap = 10;

/// Whether this card is an optional slot nobody has filled — the state the
/// faded border and the OPTIONAL tag both describe.
///
/// [ChainLink.optional] stays true for the whole life of a trainer card, because
/// that is what keeps a trainer nobody owns from blocking "Ready to ride". But
/// once a smart trainer is actually connected the card is doing a job, and
/// labelling working hardware OPTIONAL is noise — the word is there to reassure
/// a rider looking at an empty slot, not to caption a live one.
///
/// The Sensors card is optional in the same sense — an idle broadcast must not
/// block "Ready to ride" — but it is never an empty slot: it stands for the
/// rider's own sensors, and the kit draws it with a solid border and a plain
/// SENSORS eyebrow in every state. Tagging it OPTIONAL would tell a rider who
/// just chose it that they could skip it.
bool _atRest(ChainLink link) => link.key != ChainLinkKey.sensors && link.optional && link.status == LinkStatus.off;

class _ChainCardState extends State<ChainCard> with SingleTickerProviderStateMixin {
  late final AnimationController _highlight = AnimationController(
    vsync: this,
    duration: chainHighlightDuration,
    // Reduced motion is handled in [_highlighted]: the card keeps still and
    // the border still flashes. Left at the default, Android's "Remove
    // animations" would also squeeze the flash into a single frame.
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    widget.highlight?.addListener(_playHighlight);
  }

  @override
  void didUpdateWidget(covariant ChainCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlight != widget.highlight) {
      oldWidget.highlight?.removeListener(_playHighlight);
      widget.highlight?.addListener(_playHighlight);
    }
  }

  @override
  void dispose() {
    widget.highlight?.removeListener(_playHighlight);
    _highlight.dispose();
    super.dispose();
  }

  void _playHighlight() {
    _highlight.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final theme = Theme.of(context);
    final dimmed = _atRest(link);
    final border = BorderSide(
      color: dimmed ? theme.colorScheme.mutedForeground.withAlpha(90) : theme.colorScheme.border,
      width: 1.5,
    );

    final surface = AnimatedContainer(
      duration: _statusChangeDuration,
      curve: Curves.easeOut,
      decoration: ShapeDecoration(
        color: theme.colorScheme.card,
        shadows: bkCardShadow(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          // A dashed border isn't available here, so an optional card at rest is
          // marked by a faded border plus the OPTIONAL tag instead.
          side: border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: _tappable(context, _content(context)),
    );

    return _highlighted(context, surface);
  }

  /// The highlight, around the card's [surface]: the pulse and the shake move
  /// the whole card, and the accent border is drawn over the card's own.
  ///
  /// Only the border comes and goes, as the last child of a stack that is
  /// always there. Wrapping the card only while a highlight runs would build
  /// its content from scratch each time — the live drivetrain, the Ampel's
  /// pulse, a press mid-animation.
  Widget _highlighted(BuildContext context, Widget surface) {
    // An empty slot is grey, and a grey flash jumps out of nothing. The banner
    // pointing at these cards is amber — red only when something broke.
    final accent = AmpelStyle.of(
      context,
      widget.link.status == LinkStatus.problem ? LinkStatus.problem : LinkStatus.attention,
    ).color;

    return AnimatedBuilder(
      animation: _highlight,
      child: surface,
      builder: (context, surface) {
        final progress = _highlight.value;
        final card = Stack(
          fit: StackFit.passthrough,
          children: [
            surface!,
            if (_highlight.isAnimating)
              Positioned.fill(
                // The card underneath keeps every tap.
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: chainCardHighlightKey(widget.link.id),
                    decoration: ShapeDecoration(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: accent.withValues(alpha: chainHighlightBorderOpacity(progress)),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        // No movement for a rider who asked for less: the border alone still
        // says "this one". Read here, so a highlight follows the setting as it
        // is when it plays.
        if (prefersReducedMotion(context)) return card;
        return Transform(transform: chainHighlightMotion(progress), alignment: Alignment.center, child: card);
      },
    );
  }

  /// Wraps the card in its own tap target when there is somewhere to go.
  ///
  /// A ghost button rather than a bare GestureDetector, so the card picks up
  /// the pointer cursor and hover wash every other tappable surface here has.
  Widget _tappable(BuildContext context, Widget content) {
    if (widget.onTap == null) return content;
    return SizedBox(
      width: double.infinity,
      child: Button.ghost(
        style: ButtonStyle.ghost()
            .withPadding(padding: EdgeInsets.zero)
            .withBackgroundColor(hoverColor: bkCardHover(context)),
        onPressed: widget.onTap,
        child: content,
      ),
    );
  }

  Widget _content(BuildContext context) {
    final link = widget.link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        if (widget.body != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: widget.body!),
        // The checklist grows and shrinks rather than blinking in and out: when
        // the last step of a card finally ticks, the card shrinks to its
        // header as a movement the eye can follow, which is what makes
        // "that's done now" legible instead of just sudden.
        AnimatedSize(
          duration: _statusChangeDuration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: link.pendingSteps.isEmpty ? const SizedBox(width: double.infinity) : _checklist(context),
        ),
        if (widget.footer case final footer?)
          Container(
            key: chainCardFooterKey,
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Theme.of(context).colorScheme.border, width: 0.5)),
            ),
            child: footer,
          ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final link = widget.link;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 13, 6, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          TileWithAmpel(status: link.status, child: widget.tile),
          const Gap(12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.typography.base.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_atRest(link)) ...[
                      const Gap(7),
                      const OptionalTag(),
                    ],
                  ],
                ),
                StatusLine(
                  status: link.status,
                  label: widget.statusLabel,
                  meta: link.subtitleArg,
                  badges: widget.statusBadges,
                ),
                if (widget.subtitle case final subtitle? when subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle,
                      key: chainCardSubtitleKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.xSmall.copyWith(color: theme.colorScheme.mutedForeground),
                    ),
                  ),
              ],
            ),
          ),
          if (widget.onEdit != null)
            BkTouchTarget(
              child: Button.ghost(
                alignment: Alignment.center,
                onPressed: widget.onEdit,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.editLabel ?? context.i18n.chainEdit,
                      style: context.typography.small.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    Icon(LucideIcons.chevronRight, size: 15, color: theme.colorScheme.primary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// What is left to do, and only that. A ticked step has already told the
  /// rider everything it can; keeping it on screen buries the one line that
  /// still matters under a list of things that don't.
  Widget _checklist(BuildContext context) {
    final theme = Theme.of(context);
    final pending = widget.link.pendingSteps;

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colorScheme.border, width: 0.5)),
      ),
      // Steps carry their own inset (see StepRow) so the active step's
      // highlight can bleed slightly wider than the text column — but only
      // slightly: at 4 the highlight almost touched the card edge, which read
      // as a panel the card had failed to contain rather than a row inside it.
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, step) in pending.indexed)
            StepRow(
              // The first outstanding step is the next thing to do, and the
              // only one that offers instructions.
              step: step,
              active: index == 0,
              appName: widget.appName,
              onInstructions: index == 0 ? widget.onInstructions : null,
              instructionsLabel: widget.instructionsLabel,
              onSecondaryAction: index == 0 ? widget.onSecondaryAction : null,
              secondaryActionLabel: widget.secondaryActionLabel,
            ),
        ],
      ),
    );
  }
}

/// The "OPTIONAL" tag, worn by a whole card (a trainer nobody has to own) and
/// by a single step (Local control, say — see [SetupStep.optional]). Same
/// words, same weight, so a rider reads the two the same way.
class OptionalTag extends StatelessWidget {
  const OptionalTag({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.muted,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        context.i18n.chainOptional.toUpperCase(),
        style: context.typography.caption.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
    );
  }
}

/// A single checklist line. The first unfinished step is the "active" one and
/// is the only place any button appears — so there is exactly one next thing
/// to do on the card, even where it offers two answers to it.
class StepRow extends StatelessWidget {
  const StepRow({
    super.key,
    required this.step,
    required this.active,
    this.appName,
    this.onInstructions,
    this.instructionsLabel,
    this.onSecondaryAction,
    this.secondaryActionLabel,
    this.onOffer,
    this.offerLabel,
  });

  final SetupStep step;
  final bool active;

  /// An optional step's own action while another step is in front of it —
  /// "Enable local control" behind "Waiting for MyWhoosh". An offer the rider
  /// can only read about is one they never take up. Ignored on the active row
  /// (that has [onInstructions]) and on required steps, which wait their turn.
  final VoidCallback? onOffer;
  final String? offerLabel;
  final String? appName;
  final VoidCallback? onInstructions;
  final String? instructionsLabel;

  /// See [ChainCard.onSecondaryAction]. Only ever set on the active row.
  final VoidCallback? onSecondaryAction;
  final String? secondaryActionLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = chainStepText(context, step, appName: appName);
    final successStyle = AmpelStyle.of(context, LinkStatus.ready);
    final success = successStyle.text;
    final tone = step.done
        ? success
        : active
        ? theme.colorScheme.primary
        : theme.colorScheme.mutedForeground.withAlpha(120);
    final hint = text.hint;
    final showSecondary = onSecondaryAction != null && secondaryActionLabel != null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      margin: const EdgeInsets.only(bottom: 2),
      padding: EdgeInsets.symmetric(horizontal: _rowInset - 4, vertical: active ? 9 : 7),
      decoration: BoxDecoration(
        color: active ? theme.colorScheme.primary.withAlpha(15) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Container(
              key: stepTickKey,
              width: _leadingSize,
              height: _leadingSize,
              decoration: BoxDecoration(
                color: step.done ? success : Colors.transparent,
                shape: BoxShape.circle,
                border: step.done ? null : Border.all(color: tone, width: 2),
              ),
              child: step.done ? Icon(LucideIcons.check, size: 11, color: successStyle.onText) : null,
            ),
          ),
          const Gap(_leadingGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Text(
                        text.label,
                        style: context.typography.small.copyWith(
                          height: 1.35,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: step.done ? theme.colorScheme.mutedForeground : theme.colorScheme.foreground,
                        ),
                      ),
                    ),
                    // An optional step sits in the same list as the required
                    // ones, so it has to say so on the line itself — otherwise
                    // a rider who doesn't want it reads the card as unfinished
                    // forever.
                    if (step.optional) ...[
                      const Gap(7),
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: OptionalTag(),
                      ),
                    ],
                  ],
                ),
                // A hint on a finished step is only worth the space when it says
                // something the label doesn't — the gear summary, for instance.
                if (hint != null && hint.isNotEmpty && (active || !step.done || step.hintArg != null)) ...[
                  const Gap(3),
                  Text(
                    hint,
                    style: context.typography.xSmall.copyWith(height: 1.4, color: theme.colorScheme.mutedForeground),
                  ),
                ],
                if (!active && step.optional && !step.done && onOffer != null && offerLabel != null) ...[
                  const Gap(8),
                  BkTouchTarget(
                    child: Button.outline(
                      alignment: Alignment.center,
                      style: const ButtonStyle.outline(size: ButtonSize.small),
                      onPressed: onOffer,
                      child: Text(offerLabel!),
                    ),
                  ),
                ],
                if (active && (onInstructions != null || showSecondary)) ...[
                  const Gap(8),
                  // The second answer rides the same line as the first so the
                  // two read as one choice — a Wrap rather than a Row, so a
                  // long translation drops it underneath instead of clipping.
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (onInstructions != null)
                        BkTouchTarget(
                          child: PrimaryButton(
                            alignment: Alignment.center,
                            size: ButtonSize.small,
                            onPressed: onInstructions,
                            leading: const Icon(LucideIcons.bookOpen, size: 13),
                            child: Text(instructionsLabel ?? context.i18n.chainShowMeHow),
                          ),
                        ),
                      if (showSecondary)
                        BkTouchTarget(
                          child: Button.ghost(
                            alignment: Alignment.center,
                            style: const ButtonStyle.ghost(size: ButtonSize.small),
                            onPressed: onSecondaryAction,
                            child: Text(secondaryActionLabel!),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
