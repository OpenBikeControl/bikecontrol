import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_mdns_emulator.dart';
import 'package:bike_control/main.dart' show screenshotMode;
import 'package:bike_control/pages/home/chain_state.dart';
import 'package:bike_control/pages/onboarding/onboarding_methods.dart' show bluetoothFallbackBodyFor;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// A checklist step's words.
///
/// Steps read differently depending on whether they are done: a finished step
/// states a fact ("Paired over Bluetooth"), an unfinished one asks for
/// something ("Find your controller"). Keeping both wordings against one
/// [SetupStepId] means the chain model never has to carry sentences, and the
/// rider never reads an instruction for something they have already done.
class ChainStepText {
  const ChainStepText(this.label, [this.hint]);

  final String label;
  final String? hint;
}

ChainStepText chainStepText(BuildContext context, SetupStep step, {String? appName}) {
  final l = context.i18n;
  final app = appName ?? l.chainAppTitle;

  return switch (step.id) {
    SetupStepId.controllerBluetoothReady => step.done
        ? ChainStepText(l.chainStepBluetoothReady)
        : ChainStepText(l.chainStepBluetoothReadyPending, l.chainStepBluetoothReadyHint),
    SetupStepId.controllerPaired => step.done
        ? ChainStepText(l.chainStepControllerPaired)
        : ChainStepText(l.chainStepControllerPairedPending, l.chainStepControllerPairedHint),
    SetupStepId.controllerButtonsMapped => step.done
        ? ChainStepText(l.chainStepButtonsMapped)
        : ChainStepText(l.chainStepButtonsMappedPending, l.chainStepButtonsMappedHint),
    // A controller remembered from an earlier ride is asleep, not lost:
    // "wake it up", not "bring it back in range".
    SetupStepId.controllerInRange => step.done
        ? ChainStepText(l.chainStepInRange)
        : step.variant == SetupStepVariant.controllerAsleep
        ? ChainStepText(l.chainStepWakePending, l.chainStepInRangeHint)
        : ChainStepText(l.chainStepInRangePending, l.chainStepInRangeHint),
    // The one done step that says more than "done". An unlock expires, so the
    // deadline is the useful part — a bare tick would hide the fact that this
    // one comes back tomorrow.
    SetupStepId.controllerUnlocked => step.done
        ? ChainStepText(
            step.hintArg == null || screenshotMode
                ? l.chainStepUnlocked
                : step.uncertain
                ? l.chainStepUnlockedLikelyUntil(step.hintArg!)
                : l.chainStepUnlockedUntil(step.hintArg!),
          )
        : step.variant == SetupStepVariant.unlockUnconfirmed
        ? ChainStepText(l.chainStepUnlockConfirmPending, l.chainStepUnlockConfirmHint)
        : ChainStepText(
            l.chainStepUnlockedPending,
            step.variant == SetupStepVariant.zwiftRideV2 ? l.chainStepUnlockedHintRideV2 : l.chainStepUnlockedHint,
          ),
    // Only ever emitted while outstanding — once the rider has chosen, the step
    // disappears rather than sitting ticked forever on every Click V2 card.
    SetupStepId.controllerClickV2Setup => ChainStepText(
      l.chainStepClickV2Setup,
      l.chainStepClickV2SetupHint,
    ),
    // Optional, so it is only ever emitted while outstanding — the hint carries
    // the whole point, since "switch the left side on" makes no sense without
    // the reason.
    SetupStepId.controllerClickV2KeepAwake => ChainStepText(
      l.chainStepClickV2KeepAwake,
      l.chainStepClickV2KeepAwakeHint,
    ),
    SetupStepId.controllerSramSetup => step.done
        ? ChainStepText(l.chainStepSramSetup)
        : ChainStepText(l.sramSetup, l.chainStepSramSetupHint),
    SetupStepId.controllerShimanoSetup => step.done
        ? ChainStepText(l.chainStepShimanoSetup)
        : ChainStepText(l.shimanoSetup, l.chainStepShimanoSetupHint),
    // Optional, so it is only ever emitted while outstanding (restore clears the
    // backup, so it can never sit ticked). The hint is the whole offer — that
    // the derailleur's own shifting comes back — since "restore" alone says
    // nothing about what is being restored.
    SetupStepId.controllerSramRestore => ChainStepText(l.sramRestore, l.sramRestoreIntro),
    SetupStepId.trainerPaired => step.done
        ? ChainStepText(l.chainStepTrainerPaired)
        : ChainStepText(l.chainStepTrainerPairedPending),
    // Whether the trainer app has actually picked the bridge up. The label says
    // who connects to what, by the bridge's own name: "waiting for the app to
    // pick it up" read as BikeControl still trying to reach the trainer. The
    // hint names
    // the exact entry to look for, which is the thing riders miss — and, when
    // the trainer's own name is known, the entry right beside it that they
    // pick instead, which bypasses BikeControl altogether.
    // An app on this device that can never reach the bridge: telling the
    // rider to pick an entry it will never list sent them hunting for it. The
    // explanation and the setups that work are the ones the trainer's page
    // and onboarding already give.
    SetupStepId.trainerAppBridged
        when !step.done &&
            (step.variant == SetupStepVariant.bridgeBlockedBluetoothOnly ||
                step.variant == SetupStepVariant.bridgeBlockedStoreApp) =>
      ChainStepText(
        l.chainStepTrainerBridgeBlocked(app),
        '${step.variant == SetupStepVariant.bridgeBlockedStoreApp ? l.onboardingVsBlockedExplainerStoreApp(app) : l.onboardingVsBlockedExplainer(app)} '
        '${l.vsSameDeviceBlockedFix(app)}',
      ),
    SetupStepId.trainerAppBridged => step.done
        ? ChainStepText(l.chainStepTrainerBridged(app))
        : ChainStepText(
            l.chainStepTrainerBridgedPending(app, step.hintArg ?? 'BikeControl'),
            step.variant == SetupStepVariant.bridgeStaleLink
                ? l.chainStepTrainerBridgedStaleLinkHint(app, step.hintArg ?? 'BikeControl')
                : '${step.secondaryHintArg != null ? l.chainStepTrainerBridgedHint2(app, step.hintArg ?? 'BikeControl', step.secondaryHintArg!) : l.chainStepTrainerBridgedHint(step.hintArg ?? 'BikeControl', app)}'
                      '${step.variant == SetupStepVariant.bridgeMaybeAndroidApp ? ' ${l.chainStepTrainerBridgedAndroidHint(app)}' : ''}',
          ),
    // The label names the consequence rather than the feature — "MyWhoosh
    // will keep showing its own gear" — because "show your gear on screen" was
    // an offer riders walked past; the hint then says why and what to do. The
    // rare card with no app chosen gets a whole sentence of its own rather
    // than "Trainer app" glued into the placeholder, so every language reads.
    SetupStepId.trainerGearOverlay => step.done
        ? ChainStepText(l.chainStepOverlayDone)
        : ChainStepText(
            appName == null ? l.chainStepOverlayPendingNoApp : l.chainStepOverlayPending(appName),
            l.chainStepOverlayHint(app),
          ),
    SetupStepId.appSelected => step.done
        ? ChainStepText(l.chainStepAppSelected)
        : ChainStepText(l.chainStepAppSelectedPending, l.chainStepAppSelectedHint),
    SetupStepId.appConnectionMethod => step.done
        ? ChainStepText(l.chainStepAppConnectionMethod)
        : ChainStepText(l.chainStepAppConnectionMethodPending, l.chainStepAppConnectionMethodHint),
    // The hint carries the whole point: "Local Network" is an OS phrase that
    // says nothing about cycling, and the failure it causes is invisible —
    // the bridge looks switched on and simply never appears.
    SetupStepId.appLocalNetwork => step.done
        ? ChainStepText(l.chainStepAppLocalNetwork)
        : ChainStepText(l.chainStepAppLocalNetworkPending, l.chainStepAppLocalNetworkHint),
    // Only ever emitted while outstanding — it clears itself the moment the
    // app connects — so there is no done wording. The hint names the address
    // because that is the one thing the rider can check against their VPN app.
    // Each reason gets its own advice: "turn the VPN off" means nothing to a
    // phone that is simply not on Wi-Fi.
    SetupStepId.appNetworkAddress when step.variant == SetupStepVariant.networkNotVisible => ChainStepText(
      l.chainStepNetworkNotVisiblePending,
      l.chainStepNetworkNotVisibleHint(app),
    ),
    SetupStepId.appNetworkAddress => ChainStepText(
      l.chainStepNetworkAddressPending,
      switch (step.variant) {
        SetupStepVariant.networkNoWifi => l.chainStepNetworkAddressNoWifiHint(app),
        SetupStepVariant.networkNoWifiSameDevice => l.chainStepNetworkAddressNoWifiSameDeviceHint(app),
        SetupStepVariant.networkTwoNetworks => l.chainStepNetworkAddressTwoNetworksHint(step.hintArg ?? '', app),
        _ => l.chainStepNetworkAddressHint(step.hintArg ?? '', app),
      },
    ),
    // The trainer app pairs BikeControl twice, as a trainer and as a
    // controller. With the trainer already picked up, the pending copy names
    // the second tile rather than saying "connect the app" about an app that
    // is, in the rider's eyes, already connected. Where every install
    // advertises its own controller tile, the pending hint names this one:
    // with two phones on one network, "pick BikeControl" leaves the rider
    // guessing which of two lookalike tiles is theirs.
    SetupStepId.appConnected => step.done
        ? ChainStepText(
            core.settings.isInitialized && core.logic.onlyLocalConnected
                ? l.localReadyForApp(app)
                : l.chainStepAppConnected(app),
          )
        : step.variant == SetupStepVariant.controllerLinkMissing
        ? ChainStepText(l.chainStepAppControllerPending(app), l.chainStepAppControllerHint(app, _controllerTile()))
        : ChainStepText(
            l.chainStepAppConnectedPending,
            _controllerTile() == 'BikeControl'
                ? l.chainStepAppConnectedHint
                : l.chainStepAppConnectedTileHint(app, _controllerTile()),
          ),
    // Like the overlay step, the hint is the offer: "Local control" means
    // nothing on its own, and what it buys — keyboard and mouse actions on a
    // button — is the only reason to read the line at all.
    SetupStepId.appLocalControl => step.done
        ? ChainStepText(l.chainStepLocalControlDone)
        : ChainStepText(l.chainStepLocalControl, l.chainStepLocalControlHint(app)),
    SetupStepId.appBluetoothFallback => ChainStepText(
        l.bluetoothFallbackTitle,
        switch (core.settings.isInitialized ? core.settings.getTrainerApp() : null) {
          final trainerApp? => bluetoothFallbackBodyFor(l, trainerApp),
          null => l.bluetoothFallbackBodyGeneric(app),
        },
      ),
  };
}

/// The controller tile this install shows up as in the selected trainer app.
String _controllerTile() => OpenBikeControlMdnsEmulator.controllerTileNameFor(
  core.settings.isInitialized ? core.settings.getTrainerApp() : null,
);

/// The name the banner uses for a link when it has to talk about it in a
/// sentence — "Controller and Trainer app still need setting up".
String chainLinkName(BuildContext context, ChainLinkKey key) {
  return switch (key) {
    ChainLinkKey.controller => context.i18n.chainControllerTitle,
    ChainLinkKey.trainer => context.i18n.chainTrainerTitle,
    ChainLinkKey.sensors => context.i18n.sensorsChainEyebrow,
    ChainLinkKey.app => context.i18n.chainAppTitle,
  };
}
