import 'dart:async';

import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../widgets/ui/small_progress_indicator.dart';
import '../widgets/zwift_ride_v2_unlock.dart';

class UnlockPage extends StatefulWidget {
  final ZwiftUnlock device;
  const UnlockPage({super.key, required this.device});

  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> with SingleTickerProviderStateMixin {
  late final bool _wasZwiftMdnsEmulatorActive;
  late final bool _wasObpMdnsEmulatorActive;
  // Whether this page started the bridge, see [unlockBridgeStopsOnClose].
  bool _bridgeStartedByPage = false;
  // A Ride V2 whose Zwift service is hidden cannot be unlocked through the
  // bridge — nothing here can reach it — so it starts on the manual steps.
  late bool _showManualSteps = widget.device.unlockServiceHidden;

  late final bool _isInTrialPhase;

  late final Ticker _ticker;

  int _secondsRemaining = 60;

  void _isConnectedUpdate() {
    setState(() {});
    if (widget.device.isUnlocked.value) {
      _close();
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _isInTrialPhase = !IAPManager.instance.isPurchased.value && IAPManager.instance.isTrialExpired;

    _ticker = createTicker((_) {
      if (widget.device.waiting.value) {
        final waitUntil = (widget.device.connectionDate ?? DateTime.now()).add(Duration(minutes: 1));
        final secondsUntil = waitUntil.difference(DateTime.now()).inSeconds;

        if (mounted) {
          _secondsRemaining = secondsUntil;
          setState(() {});
        }
      }
    })..start();

    /*Future.delayed(Duration(seconds: 5), () {
      emulator.waiting.value = true;

      Future.delayed(Duration(seconds: 3), () {
        propPrefs.setZwiftClickV2LastUnlock(widget.device.device.deviceId, DateTime.now(), keyPrefix: widget.device.unlockKeyPrefix);
        emulator.isUnlocked.value = true;
      });
    });*/

    _wasZwiftMdnsEmulatorActive = core.zwiftMdnsEmulator.isStarted.value;
    _wasObpMdnsEmulatorActive = core.obpMdnsEmulator.isStarted.value;
    if (!_isInTrialPhase) {
      // The rider pairs the bridge in Zwift now: advertise it as Zwift lists
      // it until this page closes. Set before the first build, so the
      // instruction names the entry the bridge advertises meanwhile.
      unawaited(setZwiftUnlockInProgress(true));
      // only after first frame:

      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_wasZwiftMdnsEmulatorActive) {
          core.zwiftMdnsEmulator.stop();
          core.settings.setZwiftMdnsEmulatorEnabled(false);
        }
        if (_wasObpMdnsEmulatorActive) {
          core.obpMdnsEmulator.stopServer();
          core.settings.setObpMdnsEnabled(false);
        }

        ftmsEmulator.isConnected.addListener(_isConnectedUpdate);
        // The instruction names the bridge entry Zwift lists, and that name
        // ("BikeControl" alone, "<trainer> - BikeControl" with a trainer
        // bridged) is only settled once the bridge (re)starts.
        ftmsEmulator.isStarted.addListener(_rebuild);
        widget.device.isUnlocked.addListener(_isConnectedUpdate);
        widget.device.alreadyUnlocked.addListener(_isConnectedUpdate);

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
    _ticker.dispose();
    if (!_isInTrialPhase) {
      ftmsEmulator.isConnected.removeListener(_isConnectedUpdate);
      ftmsEmulator.isStarted.removeListener(_rebuild);
      widget.device.isUnlocked.removeListener(_isConnectedUpdate);
      widget.device.alreadyUnlocked.removeListener(_isConnectedUpdate);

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
    return Container(
      constraints: BoxConstraints(maxWidth: 400),
      padding: const EdgeInsets.symmetric(horizontal: 32.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_isInTrialPhase && !_showManualSteps)
            Text(
              IAPManager.instance.sellsBaseThroughStripe
                  ? AppLocalizations.of(context).trialExpired(IAPManager.dailyCommandLimit)
                  : AppLocalizations.of(context).unlock_yourTrialPhaseHasExpired,
            )
          else if (_showManualSteps) ...[
            Warning(
              children: [
                Text(
                  AppLocalizations.of(context).unlock_importantSetupInfo,
                  style: TextStyle(fontWeight: FontWeight.bold),
                ).small,
                Text(
                  widget.device.isRideV2
                      ? AppLocalizations.of(context).rideV2Instructions
                      : AppLocalizations.of(context).clickV2Instructions,
                ).xSmall,
                if (kDebugMode)
                  GhostButton(
                    onPressed: () {
                      widget.device.sendCommand(Opcode.RESET, null);
                    },
                    child: Text('Reset now'),
                  ),

                Button.secondary(
                  onPressed: () {
                    launchUrlString(widget.device.unlockHelpUrl);
                  },
                  leading: const Icon(LucideIcons.circleHelp),
                  child: Text(context.i18n.instructions),
                ),
              ],
            ),
            SizedBox(height: 32),
            Button.primary(
              child: Text(AppLocalizations.of(context).unlock_markAsUnlocked),
              onPressed: () {
                widget.device.markUnlockedManually();
                widget.device.setupHandshake();
                closeDrawer(context);
              },
            ),
          ] else if (!ftmsEmulator.isConnected.value) ...[
            Text(AppLocalizations.of(context).unlock_openZwift).li,
            Text(AppLocalizations.of(context).unlock_connectToBikecontrol(ftmsEmulator.advertisementName)).li,
            // The video walks through a Click V2.
            if (!widget.device.isRideV2)
              GhostButton(
                leading: Icon(LucideIcons.circlePlay),
                onPressed: () {
                  launchUrlString(
                    'https://www.reddit.com/r/BikeControl/comments/1qt9cg5/great_news_for_zwift_click_v2_owners_introducing/?utm_source=share&utm_medium=web3x&utm_name=web3xcss&utm_term=1&utm_content=share_button',
                  );
                },
                child: Text(AppLocalizations.of(context).instructionVideo),
              ),
            SizedBox(height: 32),
            Text(AppLocalizations.of(context).unlock_bikecontrolAndZwiftNetwork).small,
          ] else if (widget.device.alreadyUnlocked.value) ...[
            Text(
              widget.device.isRideV2
                  ? AppLocalizations.of(context).unlock_rideV2MightBeUnlockedAlready
                  : AppLocalizations.of(context).unlock_yourZwiftClickMightBeUnlockedAlready,
            ),
            SizedBox(height: 8),
            Text(AppLocalizations.of(context).unlock_confirmByPressingAButtonOnYourDevice).small,
          ] else if (!widget.device.isUnlocked.value)
            Text(AppLocalizations.of(context).unlock_waitingForZwift)
          else
            Text(
              widget.device.isRideV2
                  ? AppLocalizations.of(context).unlock_rideV2Unlocked
                  : AppLocalizations.of(context).unlock_clickUnlocked,
            ),
          SizedBox(height: 32),
          if (!_showManualSteps && !_isInTrialPhase) ...[
            if (widget.device.waiting.value && _secondsRemaining >= 0)
              Center(child: CircularProgressIndicator(value: 1 - (_secondsRemaining / 60), size: 20))
            else if (widget.device.alreadyUnlocked.value)
              Center(child: Icon(LucideIcons.lockKeyhole))
            else
              SmallProgressIndicator(),
            SizedBox(height: 20),
          ],
          if (!widget.device.isUnlocked.value && !_showManualSteps) ...[
            if (!_isInTrialPhase) ...[
              SizedBox(height: 32),
              Center(child: Text(AppLocalizations.of(context).unlock_notWorking).small),
            ],
            SizedBox(height: 6),
            Center(
              child: Button.secondary(
                onPressed: () {
                  setState(() {
                    _showManualSteps = !_showManualSteps;
                  });
                },
                child: Text(AppLocalizations.of(context).unlock_unlockManually),
              ),
            ),
          ],
          // Ride V2 only — the Click V2 has its own ways around the lock.
          if (widget.device.isRideV2) ...[
            Center(
              child: ZwiftRideV2SupportLine(device: widget.device, onBeforeOpen: () => closeDrawer(context)),
            ),
            SizedBox(height: 12),
          ],
          SizedBox(height: 20),
        ],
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
