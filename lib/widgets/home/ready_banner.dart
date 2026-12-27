import 'package:bike_control/pages/help_assistant/assistant_mark.dart';
import 'package:bike_control/pages/home/chain_state.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/home/ampel.dart';
import 'package:bike_control/widgets/home/chain_labels.dart';
import 'package:bike_control/utils/reduced_motion.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_motion.dart';
import 'package:bike_control/widgets/ui/bk_skeleton.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// One outstanding setup step as the banner lists it: the step, the card it
/// belongs to, and that card's fix — the same action and label as the step's
/// button on the Devices row. [onFix] is null for a step that waits on an
/// earlier one of the same card: its fix is that step's.
class ReadyBannerStep {
  const ReadyBannerStep({
    required this.linkId,
    required this.step,
    this.linkTitle,
    this.actionLabel,
    this.onFix,
    this.mark,
  });

  final String linkId;

  /// The card's name — the device or the trainer app — over the step, so
  /// "Unlock it with Zwift" says which "it".
  final String? linkTitle;
  final SetupStep step;

  /// The fix's label; null reads "Show me how", as on the Devices row.
  final String? actionLabel;
  final VoidCallback? onFix;

  /// The device's own tile — a controller's silhouette, the trainer, the
  /// app's logo — in place of the plain ring, so the list says at a glance
  /// which thing each step is about. Null keeps the ring.
  final Widget? mark;
}

typedef ControllerNotice = ({String name, Widget detail, LinkStatus status, Widget? action});

/// The one-glance answer at the top of the home screen: am I good?
///
/// Everything it says is derived from the cards below it (see [deriveBanner]),
/// so it can never contradict them. When everything is healthy it is a calm,
/// near-invisible row — a small green tick and nothing else. Only trouble gets
/// a coloured wash, so colour on this screen always means "look here".
class ReadyBanner extends StatelessWidget {
  const ReadyBanner({
    super.key,
    required this.banner,
    required this.brokenLinkName,
    this.appName,
    this.onAction,
    this.onRevealOutstanding,
    this.steps = const [],
    this.connectingNames,
    this.controllerNotice,
    this.settling = false,
    this.onAskAssistant,
  });

  /// How many steps the banner lists before "+N more".
  static const int maxSteps = 4;

  final ChainBanner banner;

  /// The display name of the link that broke — a device name reads better than
  /// a category ("Zwift Click V2 lost connection", not "Controller lost
  /// connection").
  final String? brokenLinkName;

  final String? appName;

  /// A connected controller may still be waiting for confirmation, even
  /// though the rider has completed every setup step.
  final ControllerNotice? controllerNotice;

  /// Opens the fix for [ChainBanner.targetLinkId].
  final VoidCallback? onAction;

  /// Takes the rider to every card in [ChainBanner.outstandingLinkIds]. The
  /// button runs this instead of [onAction] whenever
  /// [ChainBanner.revealsOutstandingCards].
  final VoidCallback? onRevealOutstanding;

  /// The outstanding steps, in card order. While setup is incomplete the
  /// banner lists them — up to [maxSteps], then "+N more", which runs
  /// [onRevealOutstanding] — instead of a count and a Show button.
  final List<ReadyBannerStep> steps;

  /// Right after launch, when all that stands between the rider and riding
  /// is the remembered devices reconnecting on their own: their names. The
  /// banner then reads "Connecting…" over them, calm — the same one line as
  /// "Ready to ride", so when they are back it changes words, not shape.
  final List<String>? connectingNames;

  /// The first seconds after launch, while the setup is still finding itself
  /// (see `StartupSettling`): one calm "Connecting…" line stands in for the
  /// steps, which would otherwise flip as devices turn up. It names the
  /// remembered devices on their way back, if any ([connectingNames]).
  final bool settling;

  /// Opens the help assistant with what the banner says is wrong, for the
  /// rider who doesn't get further with the fix. Offered only while
  /// something is wrong — never on a calm banner. Null hides it.
  final ValueChanged<String>? onAskAssistant;

  @override
  Widget build(BuildContext context) {
    // The list and the one-line banner are different shapes: going from one
    // to the other crossfades while the height eases, so the cards under the
    // banner glide instead of jumping.
    return BkAnimatedSwap(
      child: banner.kind == ChainBannerKind.pending && steps.isNotEmpty && !settling
          ? _stepList(context)
          : _line(context),
    );
  }

  Widget _line(BuildContext context) {
    final theme = Theme.of(context);
    final notice = banner.kind == ChainBannerKind.ready ? controllerNotice : null;
    final style = AmpelStyle.of(context, notice?.status ?? banner.status);
    final connecting = settling && banner.kind == ChainBannerKind.pending
        ? (connectingNames ?? const <String>[])
        : connectingNames;
    final neutral = connecting != null || notice?.status == LinkStatus.off;
    final ready = banner.kind == ChainBannerKind.ready && notice == null;
    final calm = ready || neutral;
    final l = context.i18n;

    final String title;
    final String subtitle;
    switch (banner.kind) {
      case ChainBannerKind.pending when connecting != null:
        title = l.chainStatusConnecting;
        subtitle = connecting.isEmpty
            ? l.readyBannerSettlingSubtitle
            : connecting.length <= 1
            ? connecting.join()
            : '${connecting.take(connecting.length - 1).join(', ')} & ${connecting.last}';
      case ChainBannerKind.ready:
        title = l.chainReadyTitle;
        final app = appName;
        subtitle = app == null
            ? l.chainReadySubtitleNoApp
            : core.settings.isInitialized && core.logic.onlyLocalConnected
            ? l.localReadyForApp(app)
            : l.chainReadySubtitle(app);
      case ChainBannerKind.broken:
        title = l.chainBrokenTitle(brokenLinkName ?? l.chainControllerTitle);
        subtitle = l.chainBrokenSubtitle;
      case ChainBannerKind.pending:
        title = l.chainStepsLeftTitle(banner.stepsLeft);
        final names = banner.outstandingKeys.map((k) => chainLinkName(context, k)).toList();
        // With the trainer already picked up and only the controller tile
        // left, "finish the Trainer app card" points back at a screen the
        // rider has already been on. Name the missing pairing instead.
        subtitle = banner.soleStep?.variant == SetupStepVariant.controllerLinkMissing
            ? l.chainPendingSubtitleController(appName ?? l.chainAppTitle)
            // The app worked earlier in this session and went away — most
            // often it was closed. Say that, and where it comes back from,
            // rather than "finish the card" about a card that was finished.
            // (An app still holding the trainer is never flagged: it is
            // plainly open, and the line above is its answer.)
            : banner.appDropped
            ? l.chainPendingSubtitleAppDropped(appName ?? l.chainAppTitle)
            // Everything set up, the app just not open yet: one calm step.
            : banner.waitingForApp
            ? l.chainPendingSubtitleOpenApp(appName ?? l.chainAppTitle)
            // A controller from an earlier ride that is only asleep is not
            // unfinished setup: say how to wake it.
            : banner.soleStep?.variant == SetupStepVariant.controllerAsleep
            ? l.chainPendingSubtitleAsleep
            : names.length == 1
            ? l.chainPendingSubtitleSingle(names.single)
            // "A, B and C" — the last name joined with "and", the rest with commas.
            : l.chainPendingSubtitleMultiple('${names.take(names.length - 1).join(', ')} & ${names.last}');
    }

    // With several cards unfinished the button shows the rider those cards
    // rather than opening whichever one comes first. Still "Show": only an
    // unfinished setup reveals, and a break keeps its "Fix".
    final action = banner.revealsOutstandingCards ? onRevealOutstanding : onAction;

    final line = Row(
      mainAxisSize: notice?.action == null ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Container(
          key: const ValueKey('ready-banner-tick'),
          width: 32,
          height: 32,
          // On their way back is neither good nor bad news yet: a quiet grey.
          // Ready wears a quiet halo: a crisp ring of the success colour.
          decoration: BoxDecoration(
            color: neutral ? theme.colorScheme.muted : style.text,
            shape: BoxShape.circle,
            boxShadow: ready && !neutral
                ? [BoxShadow(color: BkBrandColors.of(context).readyHalo, spreadRadius: 5)]
                : null,
          ),
          child: Icon(
            neutral
                ? LucideIcons.bluetooth
                : calm
                ? LucideIcons.check
                : style.icon,
            size: 18,
            color: neutral ? theme.colorScheme.foreground : style.onText,
          ),
        ),
        const Gap(12),
        Flexible(
          fit: notice?.action == null ? FlexFit.tight : FlexFit.loose,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                notice?.name ?? title,
                style: context.typography.base.copyWith(
                  fontWeight: FontWeight.w600,
                  color: calm ? theme.colorScheme.foreground : style.text,
                ),
              ),
              const Gap(2),
              notice?.detail ??
                  Text(
                    subtitle,
                    style: context.typography.small.copyWith(
                      height: 1.3,
                      color: theme.colorScheme.mutedForeground,
                    ),
                  ),
            ],
          ),
        ),
        if (banner.hasAction && action != null && connecting == null) ...[
          const Gap(8),
          BkTouchTarget(
            child: PrimaryButton(
              alignment: Alignment.center,
              size: ButtonSize.small,
              onPressed: action,
              child: Text(banner.kind == ChainBannerKind.broken ? l.chainBannerFix : l.chainBannerShow),
            ),
          ),
        ],
      ],
    );

    // The banner changes colour between calm and alarmed, so it animates
    // rather than snapping — the rider sees the screen resolve. Calm is a
    // plain card with a green tick; only trouble gets a wash and an outline,
    // so colour on this screen always means "look here".
    return AnimatedContainer(
      key: const ValueKey('ready-banner-line'),
      duration: BkMotion.of(context, const Duration(milliseconds: 260)),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 12),
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: ShapeDecoration(
        color: calm ? theme.colorScheme.card : style.wash,
        shadows: bkCardShadow(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: calm ? BorderSide.none : BorderSide(color: style.color, width: 1.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (notice?.action case final button?)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [line, button],
            )
          else
            line,
          if (!calm && notice == null && onAskAssistant != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _AskAssistantLink(onPressed: () => onAskAssistant!('$title. $subtitle')),
            ),
        ],
      ),
    );
  }

  /// Setup incomplete: the count, then each outstanding step with its fix.
  Widget _stepList(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final style = AmpelStyle.of(context, banner.status);
    final l = context.i18n;
    final shown = steps.take(maxSteps).toList();
    final more = steps.length - shown.length;

    // A few cases say more than their step's own line: an app that went away
    // after working, an app missing only its controller tile, an app that is
    // all that is left and simply not open yet, and a controller that is only
    // asleep.
    final String? subtitle = banner.soleStep?.variant == SetupStepVariant.controllerLinkMissing
        ? l.chainPendingSubtitleController(appName ?? l.chainAppTitle)
        : banner.appDropped
        ? l.chainPendingSubtitleAppDropped(appName ?? l.chainAppTitle)
        : banner.waitingForApp
        ? l.chainPendingSubtitleOpenApp(appName ?? l.chainAppTitle)
        : banner.soleStep?.variant == SetupStepVariant.controllerAsleep
        ? l.chainPendingSubtitleAsleep
        : null;

    return Container(
      key: const ValueKey('ready-banner-steps'),
      margin: const EdgeInsets.only(bottom: 12),
      // The rows' hover and pressed washes stop at the card's corners.
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.card,
        borderRadius: BorderRadius.circular(16),
        boxShadow: bkCardShadow(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: style.text, shape: BoxShape.circle),
                  child: Icon(style.icon, size: 18, color: style.onText),
                ),
                const Gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        header: true,
                        child: _StepCount(
                          text: l.chainStepsLeftTitle(banner.stepsLeft),
                          style: context.typography.base.copyWith(fontWeight: FontWeight.w600, color: cs.foreground),
                        ),
                      ),
                      BkAnimatedColumn(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (subtitle != null)
                            Padding(
                              key: ValueKey('ready-banner-subtitle-$subtitle'),
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                subtitle,
                                style: context.typography.small.copyWith(height: 1.3, color: cs.mutedForeground),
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
          // Each step grows in when it turns up and shrinks out where it
          // stood once it is done, so the rest of Ride glides rather than
          // jumps as the rider works down the list.
          BkAnimatedColumn(
            children: [
              for (final (index, step) in shown.indexed)
                Column(
                  key: ValueKey('ready-step-row-${step.linkId}-${step.step.id.name}'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (index > 0) const BkGroupedDivider(indent: _stepTextInset),
                    _StepLine(step: step, appName: appName, tone: style.text),
                  ],
                ),
              if (more > 0)
                Column(
                  key: const ValueKey('ready-step-more'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const BkGroupedDivider(indent: _stepTextInset),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(_stepTextInset - 12, 2, 16, 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: BkTouchTarget(
                          child: Button.ghost(
                            alignment: Alignment.center,
                            style: const ButtonStyle.ghost(size: ButtonSize.small),
                            onPressed: onRevealOutstanding,
                            trailing: Icon(LucideIcons.chevronRight, size: 14, color: bkAccentText(context)),
                            child: Text(
                              l.readyBannerMoreSteps(more),
                              style: context.typography.small.copyWith(
                                fontWeight: FontWeight.w600,
                                color: bkAccentText(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (onAskAssistant != null && shown.isNotEmpty) ...[
            const BkGroupedDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
              child: _AskAssistantLink(onPressed: () => onAskAssistant!(_stepQuestion(context, shown.first))),
            ),
          ],
          const Gap(6),
        ],
      ),
    );
  }

  /// The first outstanding step in words, as the rider sees it: "Zwift
  /// Click V2: Unlock it with Zwift".
  String _stepQuestion(BuildContext context, ReadyBannerStep step) {
    final label = chainStepText(context, step.step, appName: appName).label;
    final title = step.linkTitle;
    return title == null || title.isEmpty ? label : '$title: $label';
  }
}

/// "Stuck? Ask the assistant": a quiet accent link under the banner's
/// trouble, a fallback next to the fix rather than a second action. It
/// spans the card, so the whole width is the target.
class _AskAssistantLink extends StatelessWidget {
  const _AskAssistantLink({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final accent = bkAccentText(context);
    return SizedBox(
      width: double.infinity,
      child: BkTouchTarget(
        child: Button.ghost(
          key: const ValueKey('ready-banner-ask-assistant'),
          alignment: Alignment.center,
          style: const ButtonStyle.ghost(size: ButtonSize.small),
          onPressed: onPressed,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const AssistantMark(size: 15),
              Flexible(
                child: Text(
                  context.i18n.readyBannerAskAssistant,
                  style: context.typography.small.copyWith(fontWeight: FontWeight.w600, color: accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "3 steps left": when the number changes, the old count fades out as the
/// new one fades in from just below — the count visibly ticks down.
class _StepCount extends StatelessWidget {
  const _StepCount({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final label = Text(text, key: ValueKey(text), style: style);
    if (prefersReducedMotion(context)) return label;
    return AnimatedSwitcher(
      duration: BkMotion.standard,
      reverseDuration: BkMotion.exit,
      switchInCurve: BkMotion.curve,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [...previous, ?current],
      ),
      // The new count rises into place; the old one only fades — two
      // numbers sliding past each other would read as a blur.
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: child.key == label.key
            ? SlideTransition(
                position: Tween(begin: const Offset(0, 0.35), end: Offset.zero).animate(animation),
                child: child,
              )
            : child,
      ),
      child: label,
    );
  }
}

/// Where a step's words start: the card inset, the header icon and its gap —
/// so the steps line up under the count.
const double _stepTextInset = 16 + 32 + 12;

/// One outstanding step: a hollow ring in the banner's tone, the step and its
/// reason. A step the rider can act on now is one big button: the whole row
/// runs its fix, and a quiet chevron at the end says so — every step alike,
/// with no button competing with the words. The fix's label ("Set up", "Show
/// me how") is still read out, as the row's hint.
class _StepLine extends StatelessWidget {
  const _StepLine({required this.step, required this.appName, required this.tone});

  final ReadyBannerStep step;
  final String? appName;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final key = ValueKey('ready-step-${step.linkId}-${step.step.id.name}');
    final fix = step.onFix;
    final line = _line(context, fix != null);
    if (fix == null) return KeyedSubtree(key: key, child: line);
    return BkTappable(
      key: key,
      onPressed: fix,
      hint: step.actionLabel ?? context.i18n.chainShowMeHow,
      wash: true,
      child: line,
    );
  }

  Widget _line(BuildContext context, bool actionable) {
    final cs = Theme.of(context).colorScheme;
    final text = chainStepText(context, step.step, appName: appName);
    final hint = text.hint;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: BkGroupedRow.minHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Under the header icon's centre.
            SizedBox(
              width: 32,
              child: Center(
                child: step.mark != null
                    // Still to do: a slow light passes over it.
                    ? BkShimmer(child: step.mark!)
                    : Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          // The step to do now in the banner's tone; one that waits on
                          // it, quieter.
                          border: Border.all(color: actionable ? tone : cs.mutedForeground, width: 2),
                        ),
                      ),
              ),
            ),
            const Gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  if (step.linkTitle case final title? when title.isNotEmpty)
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.xSmall.copyWith(color: cs.mutedForeground, fontWeight: FontWeight.w500),
                    ),
                  Text(
                    text.label,
                    style: context.typography.small.copyWith(fontWeight: FontWeight.w600, color: cs.foreground),
                  ),
                  // In full: the reason is often the instruction itself.
                  if (hint != null && hint.isNotEmpty)
                    Text(
                      hint,
                      style: context.typography.xSmall.copyWith(height: 1.35, color: cs.mutedForeground),
                    ),
                ],
              ),
            ),
            if (actionable) ...[
              const Gap(8),
              Icon(LucideIcons.chevronRight, size: 16, color: cs.mutedForeground),
            ],
          ],
        ),
      ),
    );
  }
}
