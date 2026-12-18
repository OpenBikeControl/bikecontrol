import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/strappo.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/pages/onboarding/widgets/onboarding_theme.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// The "Then in $app" mini-guide shown at the bottom of the onboarding
/// connection step: numbered steps, a screenshot under the steps that have one,
/// and a link to the full setup guide on the marketing site.
class OnboardingAppGuide {
  const OnboardingAppGuide({required this.steps, this.screenshots = const {}, this.guideUrl});

  final List<String> steps;

  /// Screenshots by the index of the step they show: a URL, or an asset path
  /// for the ones bundled with the app.
  final Map<int, List<String>> screenshots;
  final String? guideUrl;
}

const String _shots = 'https://bikecontrol.app/images/';

/// Zwift's pairing list with the bridge in it, and its paired devices with
/// the bridge in every slot. Bundled: the website has no Zwift bridge guide.
const List<String> zwiftBridgeScreenshots = [
  'assets/guides/zwift-pair-device.jpg',
  'assets/guides/zwift-paired-devices.jpg',
];

OnboardingAppGuide onboardingGuideFor(BuildContext context, SupportedApp app) {
  final l = context.i18n;
  if (app is MyWhoosh && core.settings.getBc2BleEnabled()) {
    // Over Bluetooth MyWhoosh takes BikeControl as a steering device.
    return OnboardingAppGuide(
      steps: [l.onboardingGuideMyWhoosh1, l.onboardingGuideMyWhooshBc2Pair, l.onboardingGuideMyWhooshBc2Done],
      screenshots: const {
        0: ['assets/guides/mywhoosh-bc2-1-connection-screen.jpg'],
        1: ['assets/guides/mywhoosh-bc2-2-pair-bikecontrol.jpg'],
        2: ['assets/guides/mywhoosh-bc2-3-steering-tile.jpg'],
      },
    );
  }
  if (app is MyWhoosh) {
    return OnboardingAppGuide(
      steps: [l.onboardingGuideMyWhoosh1, l.onboardingGuideMyWhoosh2, l.onboardingGuideMyWhoosh3],
      screenshots: {
        1: ['$_shots' 'mywhoosh_obc/4-mywhoosh-connection-screen.jpg'],
        2: ['$_shots' 'mywhoosh_obc/5-mywhoosh-openbikecontrol.jpg'],
      },
      guideUrl: 'https://bikecontrol.app/blog/mywhoosh-bikecontrol-partnership/',
    );
  }
  if (app is Rouvy) {
    return OnboardingAppGuide(
      steps: [l.onboardingGuideRouvy1, l.onboardingGuideRouvy2],
      screenshots: {
        1: ['$_shots' 'blog_rouvy_screenshot.jpg'],
      },
      guideUrl: 'https://bikecontrol.app/blog/rouvy-bikecontrol-integration/',
    );
  }
  if (app is TrainingPeaks) {
    return OnboardingAppGuide(
      steps: [l.onboardingGuideTp1, l.onboardingGuideTp2, l.onboardingGuideTp3],
      guideUrl: 'https://bikecontrol.app/blog/trainingpeaks-bikecontrol-partnership/',
    );
  }
  if (app is Strappo) {
    return OnboardingAppGuide(steps: [l.onboardingGuideStrappo1, l.onboardingGuideStrappo2]);
  }
  return OnboardingAppGuide(steps: [l.onboardingGuideGeneric1(app.name), l.onboardingGuideGeneric2]);
}

/// The "Then in {app}" card: numbered steps, screenshots and a link to the full
/// guide on the marketing site.
///
/// Shared by the onboarding connection step and the home screen's trainer-app
/// instructions sheet. A rider who hits "not connected" after setup gets
/// exactly the same instructions — including the screenshots — that walked them
/// through it the first time, instead of a thinner second-hand retelling.
class OnboardingAppGuideCard extends StatelessWidget {
  const OnboardingAppGuideCard({
    super.key,
    required this.app,
    this.bordered = true,
    this.trainerName,
    this.bridgeName,
  });

  final SupportedApp app;

  /// A trainer BikeControl bridges: pairing it in the app is one more step of
  /// the same guide, not a second card after it.
  final String? trainerName;

  /// What the bridge advertises (see [OnboardingPairAsTrainerCard.bridgeName]).
  final String? bridgeName;

  /// The onboarding step draws its own border; a sheet doesn't need one.
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    // Which steps to show follows the Bluetooth method, and switching it on
    // rebuilds nothing else around this card (the done step only listens for
    // connections): listen to it here.
    return ValueListenableBuilder<bool>(
      valueListenable: core.bc2BluetoothEmulator.isStarted,
      builder: (context, _, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final guide = onboardingGuideFor(context, app);
    final scheme = Theme.of(context).colorScheme;
    final guideUrl = guide.guideUrl;
    final trainer = trainerName;
    final bridge = bridgeName ?? '${trainer ?? ''} - BikeControl';
    final zwiftBridge = trainer != null && app is Zwift;
    final steps = switch (trainer) {
      null => guide.steps,
      // Zwift takes the controller from the bridge too: one entry for every
      // slot, Controls included, replaces "pair with BikeControl".
      _ when zwiftBridge => [context.i18n.onboardingGuideGeneric1(app.name), context.i18n.onboardingGuideZwiftBridge(bridge)],
      _ => [...guide.steps, context.i18n.onboardingGuidePairTrainer(bridge)],
    };
    // The bridge in Zwift's pairing list, then every slot on it.
    final screenshots = zwiftBridge ? const {1: zwiftBridgeScreenshots} : guide.screenshots;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(bordered ? 16 : 0),
      decoration: bordered
          ? BoxDecoration(
              color: scheme.card,
              borderRadius: BorderRadius.circular(16),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: onboardingAccent(context)),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: onboardingOnAccent(context)),
                      child: Text('${i + 1}').xSmall.semiBold,
                    ),
                  ),
                  const Gap(11),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(steps[i]).small,
                          // The trainer step's catch: the bare trainer is in
                          // the same list, and picking it loses the gears.
                          if (trainer != null && i == steps.length - 1) ...[
                            const Gap(2),
                            Text(context.i18n.onboardingPairAsTrainerWarning(trainer, app.name)).xSmall.muted,
                          ],
                          // Right under the step it shows, not in a strip
                          // after all of them.
                          if (screenshots[i] case final shots? when shots.isNotEmpty)
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [for (final shot in shots) GuideScreenshot(shot)],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (guideUrl != null) ...[
            const Gap(12),
            Button.ghost(
              onPressed: () => launchUrlString(guideUrl, mode: LaunchMode.externalApplication),
              child: Row(
                children: [
                  const Icon(LucideIcons.bookOpen, size: 15),
                  const Gap(8),
                  Flexible(child: Text(context.i18n.onboardingFullSetupGuide(app.name)).small),
                  const Gap(6),
                  const Icon(LucideIcons.externalLink, size: 13),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}


/// "Pair BikeControl as your trainer" — the bridge entry to look for in the
/// trainer app, which slots to assign it to, and the warning about pairing the
/// bare trainer instead.
///
/// Shared by the onboarding connection step and the home screen's trainer card.
/// A rider whose bridge is running but hasn't been picked up yet gets these
/// exact instructions, not a paraphrase of them.
class OnboardingPairAsTrainerCard extends StatelessWidget {
  const OnboardingPairAsTrainerCard({super.key, required this.app, required this.trainerName, this.bridgeName});

  final SupportedApp app;
  final String? trainerName;

  /// What the bridge actually advertises (`ProxyDevice.advertisementName`);
  /// it depends on the trainer app, so it is preferred over a name composed
  /// from [trainerName].
  final String? bridgeName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bridgeEntry = bridgeName ?? '${trainerName ?? ''} - BikeControl';
    return
    Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: scheme.card,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.i18n.onboardingPairAsTrainerBody(app.name)).small,
        Gap(12),
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
              color: scheme.muted, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Icon(LucideIcons.radio, size: 20, color: onboardingAccent(context)),
            Gap(12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(bridgeEntry).small.semiBold,
                Text(context.i18n.onboardingVirtualTrainerGears('${app.virtualGearAmount}')).xSmall.muted,
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                color: BkStatusColors.of(context).successWash,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: BkStatusColors.of(context).success),
                ),
                Gap(5),
                DefaultTextStyle.merge(
                  style: TextStyle(color: BkStatusColors.of(context).success),
                  child: Text(context.i18n.onboardingLive).xSmall.semiBold,
                ),
              ]),
            ),
          ]),
        ),
        Gap(12),
        DefaultTextStyle.merge(
          style: TextStyle(letterSpacing: 0.8, color: scheme.mutedForeground),
          child: Text(context.i18n.onboardingSelectItFor.toUpperCase()).xSmall.semiBold,
        ),
        Gap(4),
        _slotRow(context, LucideIcons.zap, context.i18n.onboardingSlotPower, bridgeEntry, first: true),
        _slotRow(context, LucideIcons.slidersHorizontal, context.i18n.onboardingSlotControllable, bridgeEntry,
            first: false),
        _slotRow(context, LucideIcons.refreshCw, context.i18n.onboardingSlotCadence, bridgeEntry, first: false),
        // Zwift takes the controller from the same entry.
        if (app is Zwift)
          _slotRow(context, LucideIcons.gamepad2, context.i18n.onboardingSlotControls, bridgeEntry, first: false),
        Gap(12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: BkStatusColors.of(context).warningWash,
            border: Border.all(color: BkStatusColors.of(context).warning.withValues(alpha: 0.5)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(LucideIcons.triangleAlert, size: 16, color: BkStatusColors.of(context).warning),
            Gap(10),
            Expanded(
              child: Text(context.i18n.onboardingPairAsTrainerWarning(trainerName ?? '', app.name)).xSmall,
            ),
          ]),
        ),
      ]),
    );
  }
}

Widget _slotRow(BuildContext context, IconData icon, String slot, String entryName, {required bool first}) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(vertical: 7),
    decoration: first ? null : BoxDecoration(border: Border(top: BorderSide(color: scheme.border, width: 0.5))),
    child: Row(children: [
      Icon(icon, size: 15, color: onboardingAccent(context)),
      const Gap(9),
      Expanded(child: Text(slot).xSmall.semiBold),
      Flexible(child: Text(entryName, overflow: TextOverflow.ellipsis, maxLines: 1).xSmall.muted),
    ]),
  );
}

/// One guide screenshot — a URL or a bundled asset — with the gap above it.
///
/// Takes no space at all when the image can't be loaded: offline for a URL,
/// or an asset a Shorebird patch couldn't ship (code only on a computer and for
/// releases before 8.3), so the step reads as if it never had one.
class GuideScreenshot extends StatelessWidget {
  const GuideScreenshot(this.source, {super.key});

  final String source;

  @override
  Widget build(BuildContext context) {
    // Only a loaded image gets the frame; the error builder replaces it whole.
    Widget frame(BuildContext context, Widget child, int? frame, bool wasSynchronouslyLoaded) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 150, maxWidth: 320),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: child),
      ),
    );
    Widget none(BuildContext context, Object error, StackTrace? stackTrace) => const SizedBox.shrink();
    return source.startsWith('http')
        ? Image.network(source, frameBuilder: frame, errorBuilder: none)
        : Image.asset(source, frameBuilder: frame, errorBuilder: none);
  }
}
