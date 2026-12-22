import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/bike_control.dart';
import 'package:bike_control/utils/keymap/apps/biketerra.dart';
import 'package:bike_control/utils/keymap/apps/fulgaz.dart';
import 'package:bike_control/utils/keymap/apps/grimpa.dart';
import 'package:bike_control/utils/keymap/apps/kinomap.dart';
import 'package:bike_control/utils/keymap/apps/openbikecontrol.dart';
import 'package:bike_control/utils/keymap/apps/openbikecontrol_trainer_apps.dart';
import 'package:bike_control/utils/keymap/apps/panoroad.dart';
import 'package:bike_control/utils/keymap/apps/ride_cave.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/strappo.dart';
import 'package:bike_control/utils/keymap/apps/tacx.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/apps/velotoss.dart';
import 'package:bike_control/utils/keymap/apps/wahoo.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/requirements/multi.dart' show Target;
import 'package:dartx/dartx.dart';

import '../buttons.dart';
import '../keymap.dart';
import 'custom_app.dart';
import 'my_whoosh.dart';

enum AppConnectionMethod {
  zwiftBle,
  zwiftMdns,
  rouvyMdns,
  obpBle,
  obpMdns,
  obpDirCon,

  /// Buttons over Bluetooth as a CYCPLUS BC2 shifter.
  cycplusBc2Ble,
  myWhooshLink,
  local,
  remoteMouse,
  remoteKeyboard;

  /// Whether this method reaches the app over Bluetooth.
  bool get isBluetooth => switch (this) {
    zwiftBle || obpBle || cycplusBc2Ble => true,
    _ => false,
  };
}

enum ConnectionSupport {
  supported,
  beta,
  experimental,
}

/// Which Bridge (virtual shifting) connection transports a trainer app can
/// actually consume. Used by the connection-mode picker on the proxy device
/// details page to disable unsupported modes with a contextual hint.
enum TrainerConnectionType { bluetooth, wifi }

/// Why a trainer app running on the same device as BikeControl can never pick
/// up its Bridge — so virtual shifting needs a second device.
enum VsSameDeviceBlock {
  /// The app finds trainers over Bluetooth only here, and a Bluetooth
  /// peripheral is invisible to a central on the same adapter (MyWhoosh on
  /// Android, FulGaz everywhere).
  bluetoothOnly,

  /// A Microsoft Store app on Windows: the AppContainer sandbox blocks it from
  /// connecting to a network service on the same PC (Tacx Training), and
  /// Bluetooth can't reach the same device either.
  storeAppIsolation,
}

/// Why [app], on this same device, can't reach BikeControl's Bridge — or null
/// when it can (over Wi-Fi, the one transport that loops back). Read from what
/// the app declares, not from its name: [SupportedApp.virtualShiftingTransportsHere]
/// and [SupportedApp.windowsStoreApp].
VsSameDeviceBlock? vsSameDeviceBlock(SupportedApp app) {
  if (!app.virtualShiftingTransportsHere.contains(TrainerConnectionType.wifi)) {
    // A browser app reaches the bridge through the BikeControl browser
    // extension, which speaks DirCon to it over loopback.
    if (browserExtensionCarriesBridge(app)) return null;
    return VsSameDeviceBlock.bluetoothOnly;
  }
  if (HostPlatform.isWindows && app.windowsStoreApp) return VsSameDeviceBlock.storeAppIsolation;
  return null;
}

/// Whether the BikeControl browser extension carries the Bridge to [app]: a
/// browser app on this computer, with "Connect using the browser extension"
/// on. The extension reaches the Bridge over loopback DirCon, the WiFi
/// bridge's transport — so such an app takes the trainer over WiFi. Not for
/// an app on another device: the switch is hidden there and may still be on
/// from before, and that app only finds the Bridge over Bluetooth.
bool browserExtensionCarriesBridge(SupportedApp app) =>
    browserExtensionReaches(app) && core.settings.getObpBrowserEnabled();

/// Whether [app] can be reached through the BikeControl browser extension: it
/// runs in a browser ([SupportedApp.runsInBrowser]) on this computer, where a
/// page can't see this computer's own Bluetooth peripheral. Desktop only: that
/// is where browser extensions exist.
bool browserExtensionReaches(SupportedApp app) =>
    app.runsInBrowser &&
    app.supports(AppConnectionMethod.obpBle) &&
    (HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isLinux) &&
    core.settings.isInitialized &&
    core.settings.getLastTarget() == Target.thisDevice;

abstract class SupportedApp {
  final String packageName;
  final String name;
  final Keymap keymap;
  final List<KeyPair> additionalKeyPairs;
  final bool star;
  final bool officialIntegration;

  const SupportedApp({
    required this.name,
    required this.packageName,
    required this.keymap,
    required this.officialIntegration,
    this.additionalKeyPairs = const [],
    this.star = false,
  });

  List<(AppConnectionMethod, ConnectionSupport)> get connections => [];

  /// Optional asset path for the trainer app logo (only for officially supported apps).
  String? get logoAsset => null;

  /// The logo as SVG source, for an app added by an over-the-air patch: a
  /// patch can't add assets, but it can carry the drawing in code.
  String? get logoSvg => null;

  /// Whether the app has a logo of either kind.
  bool get hasLogo => logoAsset != null || logoSvg != null;

  /// Where to fetch the logo when [logoAsset] isn't bundled in this build.
  ///
  /// An over-the-air patch can't add assets on a computer or to a release
  /// before 8.3, so a logo introduced after a build shipped is missing there; see `TrainerAppLogo`.
  String? get logoUrl => null;

  /// Official website for this trainer app, surfaced as an external-link button
  /// next to the app in the trainer-app chooser. Null for apps without a site
  /// of their own (e.g. the generic custom app).
  String? get officialUrl => null;

  /// Slug for the bikecontrol.app `use-<controller>-with-<app>` how-to article.
  /// Apps without a dedicated page fall back to the generic guide.
  String get helpSlug => 'other-training-app';

  /// Extra mDNS TXT entries the Bridge adds to its `_wahoo-fitness-tnp._tcp`
  /// trainer advertisement while this app is selected, on top of the
  /// `mac-address` / `serial-number` / `ble-service-uuids` every advertisement
  /// carries.
  ///
  /// For apps that want to see a field of their own before they list a trainer
  /// (see [Tacx.mdnsProductId]). Values are ASCII; the caller encodes them.
  ///
  /// Scoped to the selected app on purpose: an identity a specific app needs
  /// is noise (at best) to every other one, and the emulator re-advertises on
  /// every trainer-app change, so switching apps swaps the TXT with it.
  Map<String, String> get trainerMdnsTxt => const {};

  /// Maps Zwift Click V2 actions to this app's corresponding actions.
  /// E.g. for Rouvy: {InGameAction.usePowerUp: InGameAction.pause, InGameAction.select: InGameAction.kudos}
  Map<InGameAction, InGameAction> get inGameActionsMapping => const {};

  /// Whether the Zwift controller emulators present themselves as a Zwift Ride.
  bool get emulatesZwiftRide => false;

  /// Whether this app unlocks a Zwift Click V2 or Ride V2 by itself once
  /// BikeControl is connected to it, so the rider has no unlock mode to pick
  /// and nothing to be told about unlocking.
  bool get unlocksZwiftControllers => false;

  /// Every in-game action this app can perform through the connection methods
  /// it offers, whether or not the rider has switched them on yet. Null when
  /// the app offers no in-game transport at all, so there is nothing to judge
  /// a default by.
  ///
  /// Gates the hard-coded defaults [Keymap.addNewButtons] hands to buttons the
  /// app's keymap doesn't cover: a Click V2's Z defaults to Zwift's Ride On
  /// bomb, which MyWhoosh has no equivalent for.
  Set<InGameAction>? get offeredInGameActions {
    final actions = <InGameAction>{};
    var known = false;
    if (supports(AppConnectionMethod.myWhooshLink)) {
      known = true;
      actions.addAll(core.whooshLink.supportedActions);
    }
    if (supports(AppConnectionMethod.obpBle) ||
        supports(AppConnectionMethod.obpMdns) ||
        supports(AppConnectionMethod.obpDirCon)) {
      known = true;
      final stored = core.settings.getObpSupportedButtons(name);
      final buttons = stored != null && stored.isNotEmpty ? stored : defaultObpSupportedButtons;
      actions.addAll(buttons.mapNotNull((b) => b.action));
    }
    // Raw controller actions: the emulators speak those, and an app's renamed
    // ones (Rouvy's Pause on Z) resolve back to them. Each emulator counts with
    // its own set — only Rouvy's network one delivers raw D-pad up/down.
    final emulators = [
      if (supports(AppConnectionMethod.zwiftBle)) core.zwiftEmulator,
      if (supports(AppConnectionMethod.zwiftMdns)) core.zwiftMdnsEmulator,
      if (supports(AppConnectionMethod.rouvyMdns)) core.rouvyMdnsEmulator,
      if (supports(AppConnectionMethod.cycplusBc2Ble)) core.bc2BluetoothEmulator,
    ];
    for (final emulator in emulators) {
      known = true;
      actions.addAll(emulator.supportedActions.where((a) => !unsupportedControllerActions.contains(a)));
    }
    return known ? actions : null;
  }

  /// OpenBikeControl actions this app lists but doesn't react to properly, so
  /// they are not offered.
  bool ignoresObpAction(InGameAction action) => false;

  /// Zwift Ride controls this app has nothing for, so they are not offered.
  Set<InGameAction> get unsupportedControllerActions => emulatesZwiftRide ? const {} : rideOnlyActions;

  /// Which Bridge transports this app can pick our trainer up on. Both by
  /// default; narrow it on apps that only look for trainers one way, so the
  /// picker stops offering a transport they will never find us on (see
  /// [FulGaz], which has no network trainer discovery at all).
  Set<TrainerConnectionType> get virtualShiftingTransports => const {
    TrainerConnectionType.bluetooth,
    TrainerConnectionType.wifi,
  };

  /// [virtualShiftingTransports] as the build of this app for the platform
  /// BikeControl runs on sees them — what counts when both run on this same
  /// device. The same unless one platform's build differs (MyWhoosh on
  /// Android pairs trainers over Bluetooth only).
  Set<TrainerConnectionType> get virtualShiftingTransportsHere =>
      HostPlatform.isAndroid ? virtualShiftingTransportsOnAndroid : virtualShiftingTransports;

  /// [virtualShiftingTransports] of this app's Android build, wherever
  /// BikeControl runs: the trainer app may be on an Android device next to a
  /// BikeControl on something else.
  Set<TrainerConnectionType> get virtualShiftingTransportsOnAndroid => virtualShiftingTransports;

  /// Whether BikeControl reaches this app over Bluetooth alone — its buttons
  /// (every one of [connections]) and its trainer ([virtualShiftingTransports])
  /// — like Grimpa. A Bluetooth peripheral is invisible to a central on the
  /// same device, so such an app always runs on another one.
  bool get reachedOverBluetoothOnly =>
      connections.every((c) => c.$1.isBluetooth) && !virtualShiftingTransports.contains(TrainerConnectionType.wifi);

  /// Whether riders can use this app in a web browser, so the BikeControl
  /// browser extension can reach it. Speaking OpenBikeControl over Bluetooth
  /// doesn't tell: native apps (TrainingPeaks Virtual) do that too.
  bool get runsInBrowser => false;

  /// Whether this app, on Windows, ships through the Microsoft Store as a
  /// sandboxed (UWP) app. Windows blocks those from connecting to a network
  /// service on the same PC, so they can't pick up a Bridge running beside
  /// them; see [vsSameDeviceBlock].
  bool get windowsStoreApp => false;

  /// Whether button presses can reach this app as simulated input — keystrokes
  /// typed locally, or the Bluetooth keyboard/mouse we pair to another device.
  ///
  /// True for nearly every app: even those with no controller protocol of their
  /// own (see [Tacx]) still have keyboard shortcuts we can type into. False
  /// only where the app reads no key and no pointer input at all, so we stop
  /// offering methods that provably cannot reach it.
  bool get acceptsSimulatedInput => true;

  /// Whether the app skips Bluetooth trainers whose advertisement carries no
  /// name. A Mac bridge sends none, so such an app never lists it there.
  bool get needsNamedBluetoothTrainer => false;

  /// Whether button presses can reach this app at all — over a controller
  /// protocol it speaks, or as simulated input we type or click.
  ///
  /// False only for apps that read no controller input of any kind (see
  /// [FulGaz]). For those the Bridge's own virtual shifting is the whole
  /// integration, which settles three things at once: there is no connection
  /// method left to pick, so not picking one is not an error; there is no
  /// reason to run on the same device; and the one thing we can be to them is
  /// a trainer, seen from a second device.
  bool get receivesButtonEvents => connections.isNotEmpty || acceptsSimulatedInput;

  /// How many virtual gears this trainer app exposes in its shifter. Drives
  /// [FitnessBikeDefinition.maxGear] when this app is active. Default 24
  /// (Zwift's virtual shifting). Override on apps that use a different count
  /// (e.g. MyWhoosh → 30).
  int get virtualGearAmount => 24;

  /// Whether this app draws a gear number of its own. With BikeControl's
  /// virtual shifting that number does not follow BikeControl's gear, which
  /// the gear overlay shows instead.
  bool get showsOwnGear => false;

  /// Default OpenBikeControl supported buttons used by the ButtonEditor
  /// before (or without) a live OBP connection. Overridden by trainer-app
  /// subclasses that ship a known-good list.
  List<ControllerButton> get defaultObpSupportedButtons => const [];

  /// Whether this app supports the given connection method.
  /// Experimental methods are excluded unless the experimental setting is enabled.
  bool supports(AppConnectionMethod method) {
    final level = supportLevel(method);
    if (level == null) return false;
    if (level == ConnectionSupport.experimental && !core.settings.getShowExperimental()) return false;
    return true;
  }

  ConnectionSupport? supportLevel(AppConnectionMethod method) {
    final match = connections.where((c) => c.$1 == method);
    return match.isEmpty ? null : match.first.$2;
  }

  bool isBeta(AppConnectionMethod method) => supportLevel(method) == ConnectionSupport.beta;

  bool isExperimental(AppConnectionMethod method) => supportLevel(method) == ConnectionSupport.experimental;

  static final List<SupportedApp> supportedApps = _createApps();

  /// Live built-in profiles can already contain edits and connected buttons.
  /// Start with a fresh template when restoring assignments.
  SupportedApp? defaultTemplate() {
    final origin = this is CustomApp ? core.settings.getCustomKeymapOrigin(name) : name;
    final trainer = core.settings.getTrainerApp()?.name;
    final apps = _createApps().where((app) => app is! CustomApp);
    return apps.firstOrNullWhere((app) => app.name == origin) ?? apps.firstOrNullWhere((app) => app.name == trainer);
  }

  static List<SupportedApp> _createApps() => [
    Panoroad(),
    MyWhoosh(),
    Zwift(),
    TrainingPeaks(),
    Biketerra(),
    Rouvy(),
    Strappo(),
    RideCave(),
    Velotoss(),
    Grimpa(),
    ...OpenBikeControlTrainerApp.all,
    Tacx(),
    FulGaz(),
    Kinomap(),
    WahooApp(),
    BikeControl(),
    OpenBikeControl(),
    CustomApp(),
  ];

  @override
  String toString() {
    return runtimeType.toString();
  }
}

/// Ride controls only Zwift itself reacts to.
const rideOnlyActions = {
  InGameAction.leftDropButton,
  InGameAction.rightDropButton,
  InGameAction.leftShiftButton2,
  InGameAction.rightShiftButton2,
  InGameAction.brake,
};

/// The Zwift controller [actions] offered for the selected app, under its own
/// names: [SupportedApp.unsupportedControllerActions] dropped, then
/// [SupportedApp.inGameActionsMapping] applied.
List<InGameAction> appControllerActions(List<InGameAction> actions) {
  final app = core.settings.getTrainerApp();
  final mapping = app?.inGameActionsMapping ?? const {};
  final unsupported = app?.unsupportedControllerActions ?? const {};
  return actions.where((a) => !unsupported.contains(a)).map((a) => mapping[a] ?? a).toList();
}

/// Reverse of [SupportedApp.inGameActionsMapping]: resolves an app-specific
/// action back to the Zwift controller action the emulators speak.
///
/// The forward mapping renames controller actions for the selected app — Rouvy
/// calls the Y button Kudos and the Z button Pause. Buttons are listed, stored
/// and delivered under the renamed action, so everything that reasons in
/// controller actions (the Zwift emulators' `sendAction`, and
/// [KeyPair.hasActiveAction]) has to undo the rename first.
///
/// Returns [action] unchanged when the selected app maps nothing onto it, which
/// covers both the apps without a mapping and the raw controller actions that
/// are the mapping's own keys.
InGameAction? resolveControllerAction(InGameAction? action) {
  final mapping = core.settings.getTrainerApp()?.inGameActionsMapping;
  return mapping?.entries.firstOrNullWhere((e) => e.value == action)?.key ?? action;
}

/// The name a stored controller [action] goes by in the selected app: a button
/// saved under the raw controller action (Rouvy's `openActionBar`, before the
/// app renamed it Up) still shows, and is matched, as the renamed one.
///
/// A % FTP "Set ERG target" preset goes by the one Set ERG Target action.
InGameAction? displayedControllerAction(InGameAction? action) => action == InGameAction.ergSetTargetPct
    ? InGameAction.ergSetTarget
    : core.settings.getTrainerApp()?.inGameActionsMapping[action] ?? action;
