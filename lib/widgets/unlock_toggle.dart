import 'package:bike_control/utils/click_v2_onboarding.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/zwift_button_status.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/main.dart' show shownTrainerAppName;
import 'package:bike_control/pages/click_v2_onboarding.dart';
import 'package:bike_control/pages/controller_settings.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// The unlock-mode section shown on both Zwift Click V2 pucks: which mode is
/// set, what it costs, and the way back into the explainer that changes it.
///
/// Deliberately not a mode picker. The explainer is the one place the choice is
/// made — it is what applies the follow-on work each mode needs (un-ignoring
/// the left puck, remapping for right-side-only, cancelling the reset timer),
/// none of which a bare dropdown did. But it does have to *name* the current
/// mode: without that the card looked identical before and after a change, and
/// picking a new mode read as having done nothing at all.
class UnlockToggle extends StatefulWidget {
  const UnlockToggle({super.key, required ZwiftClickV2 this.device});

  /// Only the left or combined controller can show an unlock action.
  const UnlockToggle.rightSide({super.key}) : device = null;

  final ZwiftClickV2? device;

  @override
  State<UnlockToggle> createState() => _UnlockToggleState();
}

class _UnlockToggleState extends State<UnlockToggle> {
  late _UnlockMode _mode = _readMode();

  _UnlockMode _readMode() {
    if (core.settings.getClickV2RightSideOnly()) return _UnlockMode.rightSideOnly;
    if (ClickV2Onboarding.unlocksWithZwift) return _UnlockMode.zwift;
    return _UnlockMode.restart;
  }

  /// The puck that carries "Unlock now" — connected first, else one known
  /// but switched off, whose page says how to bring it back.
  ZwiftClickV2? get _leftSide {
    final pucks = core.connection.devices.whereType<ZwiftClickV2>();
    return pucks.where((d) => d.isConnected).firstOrNull ?? pucks.firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final status = device != null && device.showsButtonState ? ZwiftButtonStatus(device: device) : null;
    // Zwift and Rouvy unlock the controller themselves: there is no mode to
    // pick or name. A rider who chose right-side-only keeps the way back.
    // Riders still look for "Unlock now" here, so say who does it instead.
    if (ClickV2Onboarding.trainerAppUnlocks && _readMode() != _UnlockMode.rightSideOnly) {
      final app = core.settings.getTrainerApp();
      if (app == null) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          ?status,
          Text(context.i18n.unlock_trainerAppUnlocksClickV2(shownTrainerAppName(app.name))).xSmall.muted,
        ],
      );
    }
    final left = device ?? _leftSide;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (status != null) ...[
          status,
          const Gap(12),
          const BkGroupedDivider(indent: 0),
        ],
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(_mode.title(context)).small.medium),
                BkIconButton.link(
                  icon: const Icon(LucideIcons.circleHelp, size: 16),
                  label: context.i18n.zwiftUnlockGuide,
                  onPressed: () =>
                      launchUrlString('https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps'),
                ),
              ],
            ),
            ZwiftStatusLink(
              label: context.i18n.clickV2Onboarding_setUpAgain,
              onPressed: () async {
                await context.push(const ClickV2OnboardingPage());
                if (mounted) setState(() => _mode = _readMode());
              },
            ),
          ],
        ),
        if (_mode != _UnlockMode.zwift) Text(_mode.description(context)).xSmall.muted,
        if (_mode == _UnlockMode.zwift && status == null) ...[
          if (device == null && left?.isConnected == true)
            Text(context.i18n.unlock_rightSideNoUnlock).xSmall.muted
          else if (left?.isConnected != true)
            Text(context.i18n.unlock_zwiftNeedsLeftSide).xSmall.muted,
          if (device == null && left != null)
            Align(
              alignment: Alignment.centerLeft,
              child: ZwiftStatusLink(
                key: const ValueKey('click-v2-open-left-side'),
                label: context.i18n.unlock_openLeftSide,
                icon: LucideIcons.gamepad2,
                onPressed: () async {
                  await context.push(ControllerSettingsPage(device: left));
                  if (mounted) setState(() {});
                },
              ),
            ),
        ],
      ],
    );
  }
}

/// The three states a Click V2 setup can rest in. Kept here rather than read ad
/// hoc from settings so every card names the same mode the same way.
enum _UnlockMode {
  /// Both pucks with unlocking through Zwift when needed.
  zwift,

  /// The right puck alone — nothing to unlock, ever.
  rightSideOnly,

  /// The legacy workaround: the left puck reboots itself every minute.
  restart;

  String title(BuildContext context) => switch (this) {
    _UnlockMode.zwift => context.i18n.unlock_modeZwift,
    _UnlockMode.rightSideOnly => context.i18n.clickV2Onboarding_rightOnlyTitle,
    _UnlockMode.restart => context.i18n.unlock_modeRestart,
  };

  String description(BuildContext context) => switch (this) {
    _UnlockMode.zwift => context.i18n.unlock_modeZwiftDescription,
    _UnlockMode.rightSideOnly => context.i18n.clickV2Onboarding_rightOnlyRecap,
    _UnlockMode.restart => context.i18n.unlock_modeRestartDescription,
  };
}
