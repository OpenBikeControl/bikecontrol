import 'dart:async';
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/zwift_button_status.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../widgets/zwift_ride_v2_unlock.dart';

class UnlockPage extends StatefulWidget {
  final ZwiftUnlock device;
  const UnlockPage({super.key, required this.device});

  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> {
  late final bool _wasZwiftMdnsEmulatorActive;
  late final bool _wasObpMdnsEmulatorActive;
  // Whether this page started the bridge, see [unlockBridgeStopsOnClose].
  bool _bridgeStartedByPage = false;
  // A Ride V2 whose Zwift service is hidden cannot be unlocked through the
  // bridge — nothing here can reach it — so it starts on the manual steps.
  late bool _showManualSteps = widget.device.unlockServiceHidden;

  late final bool _isInTrialPhase;
  late final bool _useBridge;

  bool _closing = false;

  void _onStatusChanged() {
    if (!mounted || _closing) return;
    final state = widget.device.buttonState.value;
    if (widget.device.isUnlocked.value && state.phase == ZwiftButtonPhase.active && !_showManualSteps) {
      _closing = true;
      _close();
    } else {
      _rebuild();
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _isInTrialPhase = !IAPManager.instance.isPurchased.value && IAPManager.instance.isTrialExpired;

    _useBridge = !_isInTrialPhase && !widget.device.unlockServiceHidden;
    widget.device.buttonState.addListener(_onStatusChanged);
    _wasZwiftMdnsEmulatorActive = core.zwiftMdnsEmulator.isStarted.value;
    _wasObpMdnsEmulatorActive = core.obpMdnsEmulator.isStarted.value;
    if (_useBridge) {
      // The rider pairs the bridge in Zwift now: advertise it as Zwift lists
      // it until this page closes. Set before the first build, so the
      // instruction names the entry the bridge advertises meanwhile.
      unawaited(setZwiftUnlockInProgress(true));
      // only after first frame:

      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_wasZwiftMdnsEmulatorActive) {
          core.zwiftMdnsEmulator.stop();
          core.settings.setZwiftMdnsEmulatorEnabled(false);
        }
        if (_wasObpMdnsEmulatorActive) {
          core.obpMdnsEmulator.stopServer();
          core.settings.setObpMdnsEnabled(false);
        }

        ftmsEmulator.isConnected.addListener(_rebuild);
        // The instruction names the bridge entry Zwift lists, and that name
        // ("BikeControl" alone, "<trainer> - BikeControl" with a trainer
        // bridged) is only settled once the bridge (re)starts.
        ftmsEmulator.isStarted.addListener(_rebuild);

        if (!ftmsEmulator.isStarted.value) {
          _bridgeStartedByPage = true;
          ftmsEmulator
              .startServer(
                mode: RetrofitMode.proxy,
                mdnsTxt: {
                  'serial-number': Uint8List.fromList('244700181'.codeUnits),
                },
              )
              .then((_) {})
              .catchError((e, s) {
                recordError(e, s, context: 'Emulator');
                core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_ERROR, e.toString()));
              });
        }
      });
    }
  }

  @override
  void dispose() {
    widget.device.buttonState.removeListener(_onStatusChanged);
    if (_useBridge) {
      ftmsEmulator.isConnected.removeListener(_rebuild);
      ftmsEmulator.isStarted.removeListener(_rebuild);

      // Back to the name and serial the selected trainer app paired.
      unawaited(setZwiftUnlockInProgress(false));
      // Before OpenBikeControl comes back: for TPV both advertise
      // `_wahoo-fitness-tnp._tcp "BikeControl"`, and a bridge left running
      // shadows the controller endpoint.
      if (unlockBridgeStopsOnClose(startedByPage: _bridgeStartedByPage)) {
        unawaited(
          ftmsEmulator.stop().catchError((Object e, StackTrace s) {
            recordError(e, s, context: 'Unlock bridge stop');
          }),
        );
      }
      if (_wasZwiftMdnsEmulatorActive) {
        core.zwiftMdnsEmulator.startServer();
        core.settings.setZwiftMdnsEmulatorEnabled(true);
      }
      if (_wasObpMdnsEmulatorActive) {
        core.obpMdnsEmulator.startServer();
        core.settings.setObpMdnsEnabled(true);
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.i18n;
    final device = widget.device;
    final showPairing = !_isInTrialPhase && !_showManualSteps && !ftmsEmulator.isConnected.value;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(device.displayName(context)).large.semiBold),
                BkIconButton.ghost(
                  icon: const Icon(LucideIcons.x, size: 20),
                  label: l.close,
                  onPressed: () => closeDrawer(context),
                ),
              ],
            ),
            const Gap(4),
            ZwiftButtonStatus(device: device, inSheet: true),
            const Gap(16),
            const BkGroupedDivider(indent: 0),
            const Gap(16),
            if (_showManualSteps) ...[
              _UnlockSteps([
                l.zwiftQuitBikeControl,
                l.zwiftOpenMainApp,
                l.zwiftSignIn,
                l.zwiftPairTrainerFirst(device.isRideV2 ? 'Zwift Ride V2' : 'Zwift Click V2'),
                l.zwiftReturnToBikeControl,
              ]),
              const Gap(16),
              Text(l.zwiftCheckAfterReturn).small.muted,
              const Gap(20),
              BkPillButton(child: Text(l.done), onPressed: () => closeDrawer(context)),
            ] else ...[
              if (_isInTrialPhase)
                Text(
                  IAPManager.instance.sellsBaseThroughStripe
                      ? l.trialExpired(IAPManager.dailyCommandLimit)
                      : l.unlock_yourTrialPhaseHasExpired,
                )
              else if (showPairing) ...[
                _UnlockSteps([l.unlock_openZwift, l.unlock_connectToBikecontrol(ftmsEmulator.advertisementName)]),
                const Gap(16),
                Text(l.unlock_bikecontrolAndZwiftNetwork).small.muted,
              ] else if (!device.isUnlocked.value && device.buttonState.value.phase != ZwiftButtonPhase.verifying)
                Text(l.unlock_waitingForZwift),
              const Gap(20),
              BkPillButton.secondary(
                onPressed: () => setState(() => _showManualSteps = true),
                child: Text(l.unlock_unlockManually, textAlign: TextAlign.center),
              ),
            ],
            if (device.isRideV2 || _showManualSteps || showPairing)
              Wrap(
                alignment: WrapAlignment.spaceEvenly,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                children: [
                  if (_showManualSteps)
                    ZwiftStatusLink(
                      icon: LucideIcons.bookOpen,
                      label: l.zwiftUnlockGuide,
                      onPressed: () => launchUrlString(device.unlockHelpUrl),
                    )
                  else if (showPairing && !device.isRideV2)
                    ZwiftStatusLink(
                      icon: LucideIcons.circlePlay,
                      label: l.instructionVideo,
                      onPressed: () => launchUrlString(
                        'https://www.reddit.com/r/BikeControl/comments/1qt9cg5/great_news_for_zwift_click_v2_owners_introducing/',
                      ),
                    ),
                  if (device.isRideV2) ZwiftRideV2SupportLine(device: device, onBeforeOpen: () => closeDrawer(context)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  void _close() {
    final title = AppLocalizations.of(context).unlock_isnowunlocked(widget.device.toString());

    final subtitle = AppLocalizations.of(context).unlock_youCanNowCloseZwift;
    core.connection.signalNotification(
      AlertNotification(LogLevel.LOGLEVEL_INFO, title),
    );

    core.flutterLocalNotificationsPlugin.show(
      id: 1339,
      title: title,
      body: subtitle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails('Unlocked', 'Device unlocked notification'),
        iOS: DarwinNotificationDetails(presentAlert: true),
      ),
    );
    closeDrawer(context);
  }
}

class _UnlockSteps extends StatelessWidget {
  const _UnlockSteps(this.steps);

  final List<String> steps;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      for (final (index, step) in steps.indexed)
        MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Container(
                constraints: const BoxConstraints(minHeight: 22, minWidth: 22),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.muted, shape: BoxShape.circle),
                child: Text('${index + 1}').xSmall.semiBold,
              ),
              Expanded(child: Text(step).small),
            ],
          ),
        ),
    ],
  );
}
