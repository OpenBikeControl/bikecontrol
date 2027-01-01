import 'package:bike_control/bluetooth/devices/zwift/ride_controller_press.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/trainer_connected_twice.dart';
import 'package:bike_control/bluetooth/devices/proxy/stale_bluetooth_link_watch.dart';
import 'package:bike_control/bluetooth/devices/proxy/trainer_silence_watch.dart';
import 'package:bike_control/bluetooth/devices/proxy/vs_trial_rules.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart'
    show refreshTrainerOnBridge, zwiftUnlockInProgress;
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/utils/trainer_connect.dart' show trainerConnectErrorMessage;
import 'package:bike_control/main.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/ble_device_ids.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/vs_trial_copy.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/utils/gear_readout.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart'
    show SupportedApp, TrainerConnectionType, browserExtensionCarriesBridge;
import 'package:bike_control/utils/keymap/apps/tacx.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart' show KeyPair;
import 'package:bike_control/utils/requirements/multi.dart' show Target;
import 'package:bike_control/utils/units.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/dircon/dircon_trainer_transport.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/emulators/definitions/proxy_bike_definition.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/emulators/transporter/bluetooth_transporter.dart' show BluetoothPeripheralUnauthorizedException;
import 'package:prop/prop.dart' hide TrainerMode;
import 'package:prop/transports/ble_trainer_transport.dart';
import 'package:prop/transports/trainer_transport.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

class ProxyDevice extends BluetoothDevice {
  static final List<String> proxyServiceUUIDs = [
    FitnessBikeDefinition.HEART_RATE_MEASUREMENT_UUID, // Heart Rate
    FitnessBikeDefinition.CYCLING_POWER_SERVICE_UUID, // Cycling Power
    FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, // Fitness Machine
    // FE-C over BLE. Some trainers (e.g. Decathlon Van Rysel D100/D500)
    // advertise this as their only service; without it here they matched no
    // trainer rule and never showed up in a scan, even though [isSmartTrainer]
    // and the transport already handle FE-C.
    FitnessBikeDefinition.FEC_BLE_SERVICE_UUID,
  ];

  /// Per-instance emulator used exclusively in proxy mode. Each proxy-mode
  /// trainer needs its own mDNS identity / peripheral so they are independent.
  // Serves on the standard Wahoo DirCon port for TrainerRoad, which ignores the
  // mDNS SRV port ([bridgeServesStandardDirconPort]).
  final DirconEmulator _proxyEmulator = DirconEmulator()..preferStandardPort = bridgeServesStandardDirconPort;

  /// Active emulator for this device. In proxy mode → own per-instance
  /// emulator; in VS modes → shared global [ftmsEmulator].
  DirconEmulator get emulator => _retrofitModeN.value == RetrofitMode.proxy ? _proxyEmulator : ftmsEmulator;

  final ValueChangeNotifier<String> onChange = ValueChangeNotifier('');

  /// True while the initial BLE connect + service discovery for this proxy is
  /// in flight. The emulator's `isStarted` only flips once startServer runs
  /// (after services are discovered); UI that needs to render a "Connecting…"
  /// state between tap and first successful start should watch this instead.
  final ValueNotifier<bool> isStarting = ValueNotifier(false);

  // ── Stable state wrappers ─────────────────────────────────────────────────
  // These mirror whichever emulator is currently active. Because the active
  // emulator can change on a mode swap, the UI should bind to these
  // ProxyDevice-level listenables instead of directly to emulator.X, so
  // bindings survive mode transitions.

  final ValueNotifier<RetrofitMode> _retrofitModeN = ValueNotifier(RetrofitMode.proxy);

  /// The current retrofit mode. Stays stable across emulator swaps.
  ValueListenable<RetrofitMode> get retrofitMode => _retrofitModeN;

  final ValueNotifier<bool> _isStartedN = ValueNotifier(false);

  /// Whether the active emulator has started. Stable across mode swaps.
  ValueListenable<bool> get isStartedListenable => _isStartedN;

  final ValueNotifier<bool> _isConnectedN = ValueNotifier(false);

  /// Whether a trainer app is connected via the active emulator. Stable across
  /// mode swaps.
  ValueListenable<bool> get isConnectedListenable => _isConnectedN;

  /// Whether BikeControl is bridging this trainer: the emulator is running, or
  /// a trainer app is already holding the virtual trainer.
  ///
  /// This — not [isConnected], which only says the Bluetooth link to the
  /// trainer is up — is what "connected" means for a trainer everywhere in the
  /// app. A trainer BikeControl can talk to but isn't bridging does nothing for
  /// the rider, and calling that "connected" is technically true and useless.
  /// Onboarding has always drawn the line here; this getter is that line, in
  /// one place, so onboarding and the home screen cannot drift apart.
  ///
  /// In the VS modes the mirrored emulator is the shared [ftmsEmulator], so
  /// its state only speaks for this trainer while this trainer's definition is
  /// attached to it. Otherwise an idle twin of the trainer being bridged (same
  /// trainer, found over WiFi and Bluetooth, sharing its saved retrofit mode)
  /// reads as bridged too.
  bool get isBridged =>
      (_isStartedN.value || _isConnectedN.value) && (_retrofitModeN.value == RetrofitMode.proxy || _fbd != null);

  /// A compact, plain-text readout of what the trainer is reporting right now
  /// — "250 W · 90 rpm · gear 12/24" — for places that want one line rather
  /// than the full metric row [showMetaInformation] builds.
  ///
  /// Deliberately gated on [isConnected], not [isBridged]: these numbers come
  /// off the trainer itself, so they are just as real, and just as worth
  /// showing, before BikeControl starts bridging it.
  String? get liveReadout {
    if (!isConnected) return null;
    if (screenshotMode) return '250 W · 90 rpm';

    final proxyDef = emulator.composite.firstOfType<ProxyBikeDefinition>();
    final fitnessDef = emulator.fitnessBike;
    final int? power = proxyDef?.powerW.value ?? fitnessDef?.powerW.value;
    final int? cadence = proxyDef?.cadenceRpm.value ?? fitnessDef?.cadenceRpm.value;

    final parts = <String>[
      if ((power ?? 0) > 0) '$power W',
      if ((cadence ?? 0) > 0) '$cadence rpm',
    ];

    // The gear only exists while BikeControl is computing it, so it appears
    // alongside the trainer's own numbers rather than instead of them.
    if (fitnessDef != null && proxyDef == null) {
      if (fitnessDef.trainerMode.value == TrainerMode.ergMode) {
        final watts = fitnessDef.ergTargetPower.value;
        if (watts != null) parts.add('ERG ${formatErgTarget(watts, percent: fitnessDef.ergPercentOf(watts))}');
      } else {
        parts.add(
          'Gear ${formatGearReadout(
            currentGear: fitnessDef.currentGear.value,
            maxGear: fitnessDef.maxGear,
            frontShiftEnabled: fitnessDef.frontShiftEnabled,
            frontPosition: fitnessDef.frontPosition,
          )}',
        );
      }
    }

    return parts.isEmpty ? null : parts.join(' · ');
  }

  final ValueNotifier<String?> _localAddressN = ValueNotifier(null);

  /// Local IPv4 address currently advertised, if any. Stable across mode swaps.
  ValueListenable<String?> get localAddress => _localAddressN;

  /// The [FitnessBikeDefinition] for this trainer while in VS mode. Attached
  /// to [ftmsEmulator]'s composite while VS is active; null in proxy mode.
  final ValueNotifier<FitnessBikeDefinition?> _fbdN = ValueNotifier(null);
  FitnessBikeDefinition? get _fbd => _fbdN.value;
  set _fbd(FitnessBikeDefinition? fbd) {
    final previous = _fbdN.value;
    _fbdN.value = fbd;
    // Letting go only counts while this entry still holds the trainer: a
    // dropped one can finish its teardown after its replacement is up.
    if (fbd != null || identical(_liveFbd.value, previous)) _liveFbd.value = fbd;
  }

  FitnessBikeDefinition? get fitnessBike => _fbd;

  /// [fitnessBike], for listeners that follow it across VS ↔ proxy switches
  /// and reconnects.
  ValueListenable<FitnessBikeDefinition?> get fitnessBikeListenable => _fbdN;

  /// [fitnessBike] of whichever entry currently holds this physical trainer,
  /// for listeners that outlive this object (the gear overlay). A trainer that
  /// drops on its own is taken off the device list and rediscovered as a new
  /// [ProxyDevice] ([Connection.disconnect]), so [fitnessBikeListenable] goes
  /// null then and stays null.
  ValueListenable<FitnessBikeDefinition?> get liveFitnessBike => _liveFbd;

  /// Shared per trainer, the same match [Connection.twinOf] makes.
  static final Map<String, ValueNotifier<FitnessBikeDefinition?>> _liveFbdByTrainer = {};
  late final ValueNotifier<FitnessBikeDefinition?> _liveFbd = _liveFbdByTrainer[twinKey] ??= ValueNotifier(null);

  /// The rider's active shifting config for this trainer. Without a saved one
  /// it carries the mode the definition runs ([_seedFitnessBikeDefinition]
  /// leaves an unsaved trainer on its capability default, Track Resistance on
  /// a grade-capable trainer), so the first edit doesn't store Target Power.
  ShiftingConfig get activeShiftingConfig =>
      core.shiftingConfigs.activeFor(trainerKey, unsavedMode: _fbd?.virtualShiftingMode.value);

  /// Test-only: attach [fbd] as the active virtual-shifting definition without
  /// starting any emulator/server. Lets the screenshot harness render the
  /// virtual-shifting gear UI instead of the "trainer doesn't advertise FTMS"
  /// warning (which shows whenever [fitnessBike] is null). Pass null to detach
  /// again, so a scene that needs the gears can leave the next one without.
  @visibleForTesting
  void debugAttachFitnessBike(FitnessBikeDefinition? fbd) {
    _fbd = fbd;
    _currentFbd = fbd;
  }

  // Note: the base class [BluetoothDevice.services] field holds the discovered
  // BLE services and is used directly when rebuilding definitions on mode switch.

  /// ProxyBikeDefinition built during [handleServices] for proxy mode.
  ProxyBikeDefinition? _proxyDef;

  /// Which emulator we currently have listeners registered on. Used by
  /// [_bindToActiveEmulator] to remove stale listeners.
  DirconEmulator? _currentlyListening;

  StreamSubscription<void>? _bridgeBudgetSub;

  /// Whether this device listens to the daily budget for the heads-up — see
  /// [_checkTrialHeadsUp].
  bool _listensForTrialHeadsUp = false;

  /// The day the "trial ends soon" heads-up was last given, shared by every
  /// trainer so one ride hears it once.
  static String? _trialHeadsUpDay;

  /// Latest [FitnessBikeDefinition] created during [_buildDefinitions]. In VS
  /// mode this is the same as [_fbd]. Kept separate so the bridge-usage
  /// tracker can read live trainer activity via [_isTrainerActive].
  FitnessBikeDefinition? _currentFbd;

  ZwiftEmulatorDefinition? _zwiftControllerEmulator;

  /// Upstream transport to the real trainer — BLE by default, DirCon for
  /// WiFi-discovered trainers.
  final TrainerTransport transport;

  bool get isWifiUpstream => transport is DirconTrainerTransport;

  StreamSubscription<({String characteristic, Uint8List value})>? _transportNotificationSub;

  ProxyDevice(super.scanResult)
    : transport = BleTrainerTransport(scanResult.deviceId),
      super(
        availableButtons: const [],
        icon: _iconFor(scanResult),
        isBeta: true,
      ) {
    _initEmulator();
  }

  /// A trainer discovered over mDNS/DirCon. [scanResult] is the synthetic
  /// BleDevice built by WifiTrainerScanner (deviceId `dircon://<name>`,
  /// services from the ad's TXT record).
  ProxyDevice.wifi(super.scanResult, {required String host, required int port})
    : transport = DirconTrainerTransport(id: scanResult.deviceId, host: host, port: port),
      super(
        availableButtons: const [],
        icon: _iconFor(scanResult),
        isBeta: true,
      ) {
    _initEmulator();
  }

  void _initEmulator() {
    _proxyEmulator.shouldAdvertise = () => !_isBridgeTrialOver;
    _proxyEmulator.deviceName = () => scanResult.name;
    _proxyEmulator.advertisementNameOverride = _proxyAdvertisementName;
    _proxyEmulator.forceIPv4 = rouvyNeedsIPv4;
    _rebindEmulatorState();
    // The wrappers outlive emulator swaps and reconnects, so these listeners
    // are added once, for the device's lifetime.
    _isStartedN.addListener(_syncStaleLinkWatch);
    _isConnectedN.addListener(_syncStaleLinkWatch);
    _retrofitModeN.addListener(_syncStaleLinkWatch);
  }

  late final StaleBluetoothLinkWatch _staleLinkWatch = StaleBluetoothLinkWatch(
    pairedBefore: core.settings.getBluetoothBridgePairedBefore,
    onPaired: () => unawaited(
      core.settings.setBluetoothBridgePairedBefore().catchError(
        (Object e, StackTrace s) => recordError(e, s, context: 'ProxyDevice.staleLinkWatch'),
      ),
    ),
  )..suspected.addListener(_logStaleLink);

  /// Into the support bundle: a rider reporting "no data after a restart"
  /// should show that the re-pair hint was up.
  void _logStaleLink() {
    if (_staleLinkWatch.suspected.value) {
      Logger.event(
        'Bluetooth bridge: no trainer app picked it up within '
        '${_staleLinkWatch.grace.inSeconds} s of starting, though one has before; '
        'showing the re-pair hint (likely a stale connection, GH #451)',
      );
    }
  }

  /// Whether the trainer app is probably holding a Bluetooth connection from
  /// before BikeControl restarted, and needs the PC removed and paired again —
  /// Windows only, see [StaleBluetoothLinkWatch].
  ValueListenable<bool> get staleBluetoothLinkSuspected => _staleLinkWatch.suspected;

  void _syncStaleLinkWatch() => _staleLinkWatch.update(
    bridgeUp: HostPlatform.isWindows && _retrofitModeN.value == RetrofitMode.bluetooth && isBridged,
    appHolds: _isConnectedN.value,
  );

  /// Test-only: drive the device-level "trainer app connected" wrapper
  /// directly, without running the active emulator's connect machinery (whose
  /// real BLE/transport futures race the widget-test fake clock).
  @visibleForTesting
  void debugSetTrainerAppConnected(bool connected) => _isConnectedN.value = connected;

  /// (Re)establish the retrofit-mode listener and the active-emulator state
  /// mirrors into our stable wrappers. Run on construction and on every
  /// (re)connect: an in-place disconnect ("No connection") detaches these (see
  /// [disconnect]) and the same ProxyDevice instance is reused on reconnect, so
  /// without re-binding here the UI wrappers (isStartedListenable /
  /// isConnectedListenable) would never track the new session — the emulator
  /// connects but the card stays stuck on "connecting".
  void _rebindEmulatorState() {
    // removeListener first so re-running this never double-subscribes (the
    // first connect already added it in the constructor).
    _retrofitModeN.removeListener(_bindToActiveEmulator);
    _retrofitModeN.addListener(_bindToActiveEmulator);
    IAPManager.instance.proChanges.removeListener(_onProChanged);
    IAPManager.instance.proChanges.addListener(_onProChanged);
    _bindToActiveEmulator();
  }

  /// Test seam for [_rebindEmulatorState] — [startProxy] performs a real BLE
  /// connect, so unit tests exercise the reconnect rebinding through this.
  @visibleForTesting
  void debugRebindEmulatorState() => _rebindEmulatorState();

  /// Await [detach], recording (not rethrowing) any failure so a teardown or
  /// mode switch keeps going. [context] names the operation in the report.
  Future<void> _detachLogged(Future<void> detach, String context) {
    return detach.catchError((Object e, StackTrace s) {
      recordError(e, s, context: 'ProxyDevice: $context');
    });
  }

  /// Detach [_fbd] from the shared emulator and dispose it. Detaching alone
  /// leaves the definition's periodic notify pump running (it holds the
  /// definition alive and keeps firing), and the next connection builds a new
  /// definition with a pump of its own — so every reconnect stacked another.
  /// Disposing only cancels the definition's timers; its notifiers stay
  /// readable, so the gear remembered for a reconnect is unaffected.
  Future<void> _releaseFbd(String context) async {
    final fbd = _fbd;
    if (fbd == null) return;
    _fbd = null;
    await _detachLogged(ftmsEmulator.detachDefinition(fbd), context);
    refreshTrainerOnBridge();
    fbd.dispose();
  }

  /// Stop the shared FTMS emulator once this device's definitions are detached
  /// and nothing else is using it.
  ///
  /// Checks [DirconEmulator.hasNothingToServe] rather than
  /// `composite.children.isEmpty` directly: a `SensorDefinition` (rider
  /// metrics BikeControl sourced itself) can still be riding along after the
  /// trainer it shared the bridge with is gone, and nothing this feature owns
  /// may ever be the reason the shared composite looks in use.
  Future<void> _stopFtmsEmulatorIfUnused() async {
    if (ftmsEmulator.hasNothingToServe && ftmsEmulator.isStarted.value) {
      await ftmsEmulator.stop();
    }
  }

  /// Restart the per-instance proxy emulator if it's running. Called when
  /// something the advertisement depends on (the selected trainer app)
  /// changes. No-op when not running or when this device is currently in a
  /// VS mode — ftmsEmulator handles itself in that case.
  Future<void> restartProxyEmulator() async {
    if (_retrofitModeN.value != RetrofitMode.proxy) return;
    await _proxyEmulator.restart();
  }

  /// React to a trainer-app change while this device is connected.
  ///
  /// Proxy mode re-advertises its own emulator (the advertised name depends on
  /// the app). A VS-mode device reconciles its ride-along controller: the
  /// controller belongs on the bridge only for apps that take their controller
  /// over it ([_attachesZwiftController]). Switching to an app that doesn't must
  /// take it back off, or the bridge keeps advertising a controller the app
  /// can't use — and it stays there until the trainer is reconnected. The
  /// composite is only mutated here; the shared emulator's re-advertise is
  /// driven by the caller.
  ///
  /// A WiFi transport (bridge or Proxy) the new app can't find moves to the
  /// mode a fresh connect would pick ([savedRetrofitMode]): Virtual Shifting
  /// over Bluetooth, or WiFi again on a same-device setup. Otherwise a bridge
  /// started for a WiFi app keeps advertising only over WiFi after the switch
  /// to a Bluetooth-only one (FulGaz, Biketerra), which never sees it.
  Future<void> onTrainerAppChanged() async {
    final current = _retrofitModeN.value;
    final usable = savedRetrofitMode;
    if (current != RetrofitMode.bluetooth &&
        usable != current &&
        !appTakesTrainerOverWifi(core.settings.getTrainerApp())) {
      if (emulator.isStarted.value) {
        await switchRetrofitMode(usable);
      } else {
        setRetrofitMode(usable);
      }
    }
    if (_retrofitModeN.value == RetrofitMode.proxy) {
      await restartProxyEmulator();
      return;
    }
    final controller = _zwiftControllerEmulator;
    if (controller == null) return;
    final attached = ftmsEmulator.composite.children.contains(controller);
    if (_attachesZwiftController && !attached) {
      ftmsEmulator.composite.attach(controller);
    } else if (!_attachesZwiftController && attached) {
      ftmsEmulator.composite.detach(controller);
    }
  }

  /// Mirror the active emulator's state notifiers into our stable wrappers.
  /// Removes listeners from the previous emulator (if any) before re-binding.
  void _bindToActiveEmulator() {
    final prev = _currentlyListening;
    if (prev != null) {
      prev.isStarted.removeListener(_mirrorIsStarted);
      prev.isConnected.removeListener(_mirrorIsConnected);
      prev.localAddress.removeListener(_mirrorLocalAddress);
      prev.isConnected.removeListener(_syncBridgeTracking);
    }

    final active = emulator;
    _currentlyListening = active;
    active.isStarted.addListener(_mirrorIsStarted);
    active.isConnected.addListener(_mirrorIsConnected);
    active.localAddress.addListener(_mirrorLocalAddress);
    active.isConnected.addListener(_syncBridgeTracking);

    // Immediately mirror current values.
    _mirrorIsStarted();
    _mirrorIsConnected();
    _mirrorLocalAddress();
  }

  void _mirrorIsStarted() => _isStartedN.value = emulator.isStarted.value;
  void _mirrorIsConnected() => _isConnectedN.value = emulator.isConnected.value;
  void _mirrorLocalAddress() => _localAddressN.value = emulator.localAddress.value;

  bool get _isBridgeSession => _isConnectedN.value && _retrofitModeN.value != RetrofitMode.proxy;

  /// Pro started (or ended) while the trainer app stays connected: the
  /// connection never changes, so without this a session that began before a
  /// purchase kept counting down the daily trial and ended virtual shifting
  /// mid-ride despite Pro. Only a bridging trainer reacts: the tracker is
  /// shared, and an idle one would stop another trainer's session.
  void _onProChanged() {
    if (_isBridgeSession) _syncBridgeTracking();
  }

  void _syncBridgeTracking() {
    final isBridgeSession = _isBridgeSession;
    final isPro = IAPManager.instance.isProEnabledForCurrentDevice;
    if (isBridgeSession && !isPro) {
      if (core.bridgeUsageTracker.isExhausted) {
        // Already at the daily limit — pause advertising so no new clients can
        // discover us, but keep the transport pipeline + upstream BLE alive.
        scheduleMicrotask(() => unawaited(emulator.pauseAdvertising()));
        return;
      }
      core.bridgeUsageTracker.startSession(isActive: _isTrainerActive);
      _bridgeBudgetSub ??= core.bridgeUsageTracker.onBudgetExhausted.listen((_) {
        if (IAPManager.instance.isProEnabledForCurrentDevice) return;
        scheduleMicrotask(() => unawaited(emulator.pauseAdvertising()));
        _announceBridgeTrialOver(midRide: true);
      });
      if (!_listensForTrialHeadsUp) {
        _listensForTrialHeadsUp = true;
        core.bridgeUsageTracker.usedTodayListenable.addListener(_checkTrialHeadsUp);
      }
    } else {
      core.bridgeUsageTracker.stopSession();
    }
  }

  /// True when the current retrofit mode needs a Bridge transport (wifi /
  /// bluetooth) but the non-Pro user has already burned today's
  /// budget. Proxy mode is unaffected.
  bool get _isBridgeTrialOver => isBridgeTrialOver;

  /// Whether today's virtual shifting trial is over for this trainer — see
  /// [vsTrialOver]. Ride's shifting card shows it.
  bool get isBridgeTrialOver => vsTrialOver(
    mode: _retrofitModeN.value,
    isPro: IAPManager.instance.isProEnabledForCurrentDevice,
    exhausted: core.bridgeUsageTracker.isExhausted,
  );

  /// [trainerConnectGate] for connecting this trainer in [mode], with the
  /// live entitlement and today's virtual shifting budget.
  static TrainerConnectGate trainerConnectGateFor(RetrofitMode mode) => trainerConnectGate(
    mode: mode,
    isPro: IAPManager.instance.isProEnabledForCurrentDevice,
    trialExpired: IAPManager.instance.isTrialExpired,
    vsBudgetExhausted: core.bridgeUsageTracker.isExhausted,
  );

  /// A couple of minutes before the daily budget runs out, while it is
  /// counting down: say so once, so the end is not a surprise mid-ride.
  void _checkTrialHeadsUp() {
    final tracker = core.bridgeUsageTracker;
    if (!tracker.isCountingDown) return;
    final now = DateTime.now();
    final today = '${now.year}-${now.month}-${now.day}';
    final remaining = tracker.remainingToday;
    if (!vsTrialEndingSoon(remaining: remaining, alreadyWarned: _trialHeadsUpDay == today)) return;
    _trialHeadsUpDay = today;
    // Rounded up: with 1:30 left, "2 minutes" is the honest reading.
    final minutes = (remaining.inSeconds / 60).ceil();
    final copy = VsTrialCopy.current(AppLocalizations.current);
    final title = copy.endingSoonTitle(minutes);
    final body = copy.endingSoonBody;
    core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_INFO, '$title — $body'));
    _showTrialNotification(id: 1341, title: title, body: body);
  }

  /// [midRide]: the budget ran out while the trainer app was connected — it
  /// keeps its connection, so the ride goes on. Otherwise the trainer just
  /// connected with the budget already gone, and the app won't find it.
  void _announceBridgeTrialOver({required bool midRide}) {
    final copy = VsTrialCopy.current(AppLocalizations.current);
    core.connection.signalNotification(
      vsTrialOverAlert(copy, midRide: midRide, appName: core.settings.getTrainerApp()?.name),
    );
    _showTrialNotification(
      id: 1340,
      title: copy.overTitle,
      body: midRide ? copy.overMidRideBody : copy.alreadyOverBody,
    );
  }

  void _showTrialNotification({required int id, required String title, required String body}) {
    core.flutterLocalNotificationsPlugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('BridgeTrial', 'Bridge Trial Status'),
        iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
      ),
    );
  }

  /// Build [_proxyDef] and an internal FBD from the freshly-discovered BLE
  /// services. [_fbd] is only assigned (and [_currentFbd] updated) once the
  /// FBD is actually attached to ftmsEmulator — don't set [_fbd] here so
  /// [disconnect] doesn't try to detach a definition that was never attached.
  FitnessBikeDefinition _buildDefinitions(List<BleService> services) {
    final shouldAdvertiseZwift = _shouldAdvertiseZwift;
    _proxyDef = ProxyBikeDefinition(
      services: services,
      device: scanResult,
      data: _proxyEmulator.data,
      transport: transport,
    );

    _zwiftControllerEmulator = ZwiftEmulatorDefinition(device: device, asRide: () => RideControllerPress.emulatesRide);

    final fbd = FitnessBikeDefinition(
      connectedDevice: scanResult,
      connectedDeviceServices: services,
      data: ftmsEmulator.data,
      shouldAdvertiseZwift: shouldAdvertiseZwift,
      transport: transport,
    );
    _seedFitnessBikeDefinition(fbd);
    return fbd;
  }

  bool get _shouldAdvertiseZwift {
    final trainerApp = core.settings.getTrainerApp();
    return trainerApp is Rouvy || trainerApp is Zwift;
  }

  /// Whether the rider rides the trainer's own gears ([ShiftingConfig.useTrainerGears]):
  /// a trainer that shifts by itself and reports its gear. Beta testers only
  /// for now.
  bool get usesTrainerGears => trainerGearsSetting && (fitnessBike?.hasTrainerOwnGearSource ?? false);

  /// What "Use the trainer's gears" stands at: the rider's choice, or until
  /// they make one, whether the trainer shifts by itself whatever BikeControl
  /// sends ([FitnessBikeDefinition.trainerShiftsByItself]) — BikeControl's
  /// gear would only stack on top of it.
  bool get trainerGearsSetting => _trainerGearsSetting(fitnessBike);

  bool _trainerGearsSetting(FitnessBikeDefinition? def) =>
      core.shiftingConfigs.activeFor(trainerKey).useTrainerGears ?? (def?.trainerShiftsByItself ?? false);

  /// The trainer's own gear as its host reports it (a smart bike's own
  /// shifters, read on its vendor service): handed to the definition now and
  /// to every one created later for this trainer.
  void reportTrainerOwnGear(TrainerOwnGear? gear) {
    _reportedOwnGear = gear;
    fitnessBike?.reportTrainerOwnGear(gear);
  }

  TrainerOwnGear? _reportedOwnGear;

  /// Whether the trainer connected here can shift by itself and report its
  /// gear, so "Use the trainer's gears" has something to offer.
  bool get offersTrainerGears {
    final def = fitnessBike;
    return def != null && (def.hasTrainerOwnGearService || def.hasTrainerOwnGearSource);
  }

  /// Whether the bridge pushes its own gear to the trainer app
  /// ([FitnessBikeDefinition.reportGearToApp]): Rouvy and Zwift show that gear
  /// in their readout ("GEAR 14", or "GEAR 2-14" with the front derailleur),
  /// so the rider sees BikeControl's gear there while BikeControl shifts.
  /// Rouvy's own on-screen shift buttons only move its readout — it tells the
  /// bridge nothing — and its next gear poll puts BikeControl's gear back.
  bool get reportsGearToApp {
    if (!core.settings.isInitialized) return false;
    final app = core.settings.getTrainerApp();
    return app is Rouvy || app is Zwift;
  }

  /// A Tacx NEO ("Tacx Neo 2T 12345", "Tacx Neo 3M", …), the trainer line with
  /// road feel.
  @visibleForTesting
  static bool isTacxNeo(String? name) => RegExp(r'^\s*(tacx\s+)?neo\b', caseSensitive: false).hasMatch(name ?? '');

  void _wireGears(FitnessBikeDefinition def) {
    def.reportGearToApp = () => reportsGearToApp;
    // Zwift reads the gear page of a GET reply bare, Rouvy wrapped.
    def.gearIndexPageUnwrapped = () => core.settings.isInitialized && core.settings.getTrainerApp() is Zwift;
    def.offerRoadFeel = () => core.settings.isInitialized && core.settings.getTrainerApp() is TrainingPeaks;
    def.offerTacxTrainerService = () => core.settings.isInitialized && core.settings.getTrainerApp() is Tacx;
    def.zwiftRoadFeel = () =>
        core.settings.isInitialized && core.settings.getTrainerApp() is Zwift && isTacxNeo(scanResult.name);
    // Read for every rider: it only asks, and it is what tells a rider whose
    // shifter is connected to the trainer why BikeControl cannot reach it.
    def.readTrainerOwnGear = () => true;
    def.useTrainerOwnGears = () => _trainerGearsSetting(def);
    def.resetTrainerOwnGear = () => !_trainerGearsSetting(def);
    if (_reportedOwnGear case final gear? when def.trainerOwnGear.value == null) {
      def.reportTrainerOwnGear(gear);
    }
    def.syncTrainerOwnGear();
    if (identical(_gearSyncedDef, def)) return;
    final previous = _gearSyncListener;
    if (previous != null) core.shiftingConfigs.removeListener(previous);
    void onConfigs() => def.syncTrainerOwnGear();
    core.shiftingConfigs.addListener(onConfigs);
    _gearSyncedDef = def;
    _gearSyncListener = onConfigs;
    // Lives as long as the definition, which disposes its notifier.
    def.trainerOwnShifter.addListener(() => _noticeTrainerShifter(def));
  }

  /// Once per connection: the trainer's own shifter is connected to the
  /// trainer, so BikeControl cannot reach it, and its presses shift the
  /// trainer rather than BikeControl.
  void _noticeTrainerShifter(FitnessBikeDefinition def) {
    if (!identical(_gearSyncedDef, def) || _trainerShifterNoticed) return;
    if (!def.trainerShifterConnected || def.trainerGearsInEffect.value) return;
    _trainerShifterNoticed = true;
    final name = def.trainerOwnShifter.value?.name ?? '';
    final l10n = AppLocalizations.current;
    final text = l10n.trainerShifterOnTrainer(name.isEmpty ? 'VS200' : name);
    core.connection.signalNotification(
      AlertNotification(
        LogLevel.LOGLEVEL_INFO,
        '$text ${l10n.trainerShifterOnTrainerUseGears}',
      ),
    );
  }

  bool _trainerShifterNoticed = false;

  /// The definition [_gearSyncListener] keeps in step with the shifting
  /// settings — one listener, however often the definition is re-seeded.
  FitnessBikeDefinition? _gearSyncedDef;
  VoidCallback? _gearSyncListener;

  @visibleForTesting
  void debugWireGears(FitnessBikeDefinition def) => _wireGears(def);

  /// True when [_zwiftControllerEmulator] rides along in the composite next to
  /// the FBD, adding the Zwift *Ride* service (`0000fc82-…`).
  ///
  /// Zwift only; Rouvy would lose Virtual Shifting over it and gets its
  /// controller from the standalone endpoint instead. Reasoning in `prop`.
  bool get _attachesZwiftController {
    if (_zwiftControllerEmulator == null) return false;
    return core.settings.getTrainerApp() is Zwift;
  }

  /// The name the bridge advertises under for the selected trainer app; null
  /// leaves the usual `<trainer> - BikeControl` in place. Read on every
  /// advertisement, so it follows the trainer app as it changes.
  ///
  /// While a controller is being unlocked ([zwiftUnlockInProgress]) the rider
  /// pairs the bridge in Zwift, so it takes the Zwift name for every app but
  /// Rouvy, and gives it back when the unlock ends.
  @visibleForTesting
  String? bridgeAdvertisementName() => switch (core.settings.getTrainerApp()) {
    Rouvy() => rouvyAdvertisementNameFor(scanResult.name),
    Zwift() => zwiftAdvertisementNameFor(scanResult.name),
    _ when zwiftUnlockInProgress.value => zwiftAdvertisementNameFor(scanResult.name),
    _ => null,
  };

  /// The name the Proxy-mode emulator advertises under: Rouvy's, so a rider
  /// switching the trainer between Virtual Shifting and Proxy keeps the
  /// trainer Rouvy paired (and Rouvy doesn't take it for a BikeControl
  /// device). The Zwift name stays with the bridge: a proxied trainer keeps
  /// its device serial ([_bridgeSerialNumber]), so it keeps its usual name.
  String? _proxyAdvertisementName() =>
      core.settings.getTrainerApp() is Rouvy ? rouvyAdvertisementNameFor(scanResult.name) : null;

  /// Whether the bridge currently advertises the Zwift identity: Zwift is the
  /// trainer app, or a controller is being unlocked through Zwift (not for
  /// Rouvy, which keeps its own name).
  bool get _advertisesZwiftIdentity {
    final app = core.settings.getTrainerApp();
    return app is Zwift || (app is! Rouvy && zwiftUnlockInProgress.value);
  }

  /// Rouvy: the trainer name with a neutral suffix. Reasoning in `prop`
  /// ([DirconEmulator.advertisementNameOverride]).
  static String rouvyAdvertisementNameFor(String? trainerName) {
    final composed = trainerName == null || trainerName.isEmpty ? _bridgeSuffix : '$trainerName - $_bridgeSuffix';
    return composed.toLowerCase().contains('bikecontrol') ? _bridgeSuffix : composed;
  }

  static const _bridgeSuffix = 'Bridge';

  /// Zwift: advertise the bridge under a name that doesn't embed the trainer's
  /// name — "BikeControl" plus the trainer's trailing identifier
  /// ("KICKR CORE 73D3" → "BikeControl 73D3"), so several trainers stay
  /// distinguishable. The first candidate that neither contains the trainer
  /// name nor is contained in it wins.
  static String zwiftAdvertisementNameFor(String? trainerName) {
    final name = trainerName?.trim() ?? '';
    final tokens = name.split(RegExp(r'[\s_-]+')).where((t) => t.isNotEmpty).toList();
    final id = tokens.length > 1 && RegExp(r'^[A-Za-z0-9]*[0-9][A-Za-z0-9]*$').hasMatch(tokens.last)
        ? tokens.last
        : null;
    final candidates = [if (id != null) 'BikeControl $id', 'BikeControl', _bridgeSuffix, 'Virtual Trainer'];
    if (name.isEmpty) return candidates.first;
    final lower = name.toLowerCase();
    return candidates.firstWhere((c) {
      final candidate = c.toLowerCase();
      return !candidate.contains(lower) && !lower.contains(candidate);
    }, orElse: () => candidates.last);
  }

  /// Rouvy needs an IPv4-only listener; the controller endpoint has bound one
  /// for it for a while. Reasoning in `prop` ([DirconEmulator.forceIPv4]).
  @visibleForTesting
  bool rouvyNeedsIPv4() => needsIPv4For(core.settings.getTrainerApp());

  /// The app-keyed half of [rouvyNeedsIPv4], shared with the standalone
  /// sensor advertisement (`Connection.initialize`) so both DIRCON listeners
  /// bind the same way for the same app.
  static bool needsIPv4For(SupportedApp? app) => app is Rouvy;

  /// The entry a rider picks in their trainer app — what the UI tells them to
  /// look for. Usually `emulator.advertisementName`; exposed on ProxyDevice so
  /// the UI doesn't dereference through the contextual `emulator` getter.
  String get advertisementName => listedNameFor(
    advertised: emulator.advertisementName,
    mode: _retrofitModeN.value,
    isWindows: HostPlatform.isWindows,
    computerName: HostPlatform.isWindows ? Platform.localHostname : null,
    bluetoothLocalName: emulator.bluetoothLocalName.value,
  );

  /// Changes when the Bluetooth bridge starts or stops advertising, which can
  /// change [advertisementName] — rebuild on it.
  ValueListenable<String?> get bluetoothLocalName => emulator.bluetoothLocalName;

  /// What the trainer app lists the bridge as. Windows can't put a name in a
  /// Bluetooth advertisement, so over Bluetooth a phone lists the PC under its
  /// own name — the computer name unless the rider renamed it — never
  /// `<trainer> - BikeControl` (GH #451). Elsewhere a Bluetooth advertisement
  /// carries [bluetoothLocalName] — the name cut to fit the 31-byte packet
  /// ("Wahoo KICKR 1EB7 - Bik"). Over WiFi the advertised name holds.
  @visibleForTesting
  static String listedNameFor({
    required String advertised,
    required RetrofitMode mode,
    required bool isWindows,
    required String? computerName,
    String? bluetoothLocalName,
  }) {
    if (mode != RetrofitMode.bluetooth) return advertised;
    if (!isWindows) {
      return bluetoothLocalName == null || bluetoothLocalName.isEmpty ? advertised : bluetoothLocalName;
    }
    if (computerName == null || computerName.trim().isEmpty) return advertised;
    return computerName.trim();
  }

  /// The bridge's TXT record for the selected trainer app. Passed to the
  /// emulator as a builder, so a re-advertise after an app change picks up
  /// the fields of the new app.
  @visibleForTesting
  Map<String, Uint8List> trainerMdnsTxt() => trainerMdnsTxtFor(
    core.settings.getTrainerApp(),
    serialNumber: _bridgeSerialNumber(),
  );

  /// The Zwift-named bridge ([zwiftAdvertisementNameFor]) gets its own serial
  /// so it shows up as a new device. Everything else keeps the device serial,
  /// which is what other trainer apps paired — so it comes back unchanged once
  /// an unlock ends.
  String _bridgeSerialNumber() {
    final zwiftNamed = _retrofitModeN.value != RetrofitMode.proxy && _advertisesZwiftIdentity;
    // Seeded with the id as universal_ble 2 reported it (upper-case on all but
    // Windows): trainer apps recognise the bridge they paired by this serial,
    // so the lower-case ids of universal_ble 3 must not change it.
    final seedId = legacyCaseBleDeviceId(scanResult.deviceId);
    return mdnsSerialNumber(zwiftNamed ? 'zwift:$seedId' : seedId);
  }

  /// Whether the bridge advertises 16-bit services bare (`1826`) or in the
  /// `0x1826` form. Rouvy (and Zwift, MyWhoosh, TPV) parse the `0x` form and
  /// silently drop a bare one; Tacx Training does the opposite. So it follows
  /// the selected trainer app, re-evaluated on every advertisement. Shared
  /// with the standalone sensor advertisement (`Connection.initialize`).
  static bool bareShortServiceUuidsFor(SupportedApp? app) => app is Tacx;

  bool _bareShortServiceUuids() => bareShortServiceUuidsFor(core.settings.getTrainerApp());

  /// TXT record for the Bridge's `_wahoo-fitness-tnp._tcp` advertisement.
  ///
  /// [SupportedApp.trainerMdnsTxt] contributes whatever fields the selected app
  /// needs on top of these. It is applied last so an app can also correct one
  /// of the defaults if it ever has to.
  static Map<String, Uint8List> trainerMdnsTxtFor(SupportedApp? app, {required String serialNumber}) => {
    'mac-address': Uint8List.fromList(BikeControlMdnsMarkers.macAddress.codeUnits),
    'serial-number': Uint8List.fromList(serialNumber.codeUnits),
    for (final e in (app?.trainerMdnsTxt ?? const <String, String>{}).entries)
      e.key: Uint8List.fromList(e.value.codeUnits),
  };

  /// The gear each trainer was last left in, by [trainerKey].
  ///
  /// A connection rebuilds the [FitnessBikeDefinition] from scratch, and a
  /// fresh one starts at its neutral gear — so before this, every reconnect
  /// handed the rider back the middle gear. On a trainer that drops every
  /// minute (reported on a Van Rysel HT: five drops in four minutes) that made
  /// virtual shifting unusable rather than merely annoying — the gear was wiped
  /// before the rider could feel it, the overlay read a permanent 15/30, and no
  /// shift ever reached the flywheel.
  ///
  /// Static because it has to outlive both the definition and the device
  /// instance: a BLE drop plus rediscovery can produce a new [ProxyDevice] for
  /// the same physical trainer. Deliberately *not* persisted — resuming the
  /// gear a rider was in belongs to the ride they are in, not to one they rode
  /// last week.
  static final Map<String, int> _lastGearByTrainer = {};

  @visibleForTesting
  static void debugClearRememberedGears() => _lastGearByTrainer.clear();

  void _seedFitnessBikeDefinition(FitnessBikeDefinition def) {
    final stored = core.shiftingConfigs.storedActiveFor(trainerKey);
    final cfg = stored ?? core.shiftingConfigs.activeFor(trainerKey);
    def.setMaxGear(cfg.maxGear);
    def.setBicycleWeightKg(cfg.bikeWeightKg);
    def.setRiderWeightKg(cfg.riderWeightKg);
    def.setGradeSmoothingEnabled(cfg.gradeSmoothing);
    def.setCadenceFilterEnabled(cfg.cadenceFilterEnabled);
    def.setDifficultyPct(cfg.difficultyPct);
    def.setRealChainRatio(cfg.realChainRatio, setByRider: cfg.hasRealChain);
    def.setErgPreferences(
      stepW: cfg.ergStepW,
      stepPct: cfg.ergStepPct,
      unit: cfg.ergUnit,
      startSource: cfg.ergStartSource,
    );
    def.setPowerLockAutoRelease(cfg.powerLockAutoRelease);
    _wireGears(def);
    def.onPowerLockReleased = () {
      // Zone mode's hold let go because the rider stopped: Zone mode tells
      // them itself, it was not their Power Lock.
      if (core.zoneMode.status.value.enforcing) return;
      core.connection.signalNotification(
        AlertNotification(LogLevel.LOGLEVEL_INFO, AppLocalizations.current.powerLockReleased),
      );
    };
    // A rider who saved a config chose their mode; honour it. With no saved
    // config, let the definition manage the capability-based default (Track
    // Resistance on a grade-capable trainer) rather than the generic Target
    // Power, which runs virtual shifting like ERG and reads as "shifting does
    // nothing"; it re-derives once the FTMS feature probe lands.
    if (stored != null) {
      def.setVirtualShiftingMode(stored.mode);
    } else {
      def.useDefaultVirtualShiftingMode();
    }
    def.setChainringTeeth(cfg.smallChainringTeeth, cfg.largeChainringTeeth, middle: cfg.middleChainringTeeth);
    def.setFrontShiftEnabled(cfg.frontShiftEnabled);
    if (cfg.gearRatios != null) {
      def.setGearRatios(cfg.gearRatios!);
    }
    _restoreAndTrackGear(def);

    // Seed whatever external heart rate is already resolved right now — this
    // is the single funnel every fresh FBD goes through (initial connect,
    // proxy→VS switch, and applyTrainerSettings re-seeding the current one),
    // so a trainer that connects mid-ride, after the rider already picked a
    // steady external source, doesn't sit with no heart rate on the wire
    // until SensorBridgeBinding's next change-driven push happens to fire.
    // Harmless no-op (re-sets the same value) on the applyTrainerSettings
    // path, which re-seeds an already-live FBD rather than a fresh one.
    def.setExternalHeartRate(core.sensors.resolved(SensorQuantity.heartRate).value);
    // Cadence and power get the same treatment — same funnel, same gap
    // (Phase 1 fixed it for heart rate above; this closes it for the other
    // two) — but GUARDED on a non-null value rather than passed through
    // unconditionally like heart rate is. Unlike _relayedHeartRateBpm
    // (nullable), FitnessBikeDefinition's trainer-side cadence/power fields
    // are non-nullable ints defaulting to 0, so an unconditional
    // setExternalCadence(null)/setExternalPower(null) here would latch the
    // resolved cadenceRpm/powerW notifiers at 0 for EVERY rider on every
    // connect — including one with no external source selected at all —
    // which would both regress the "nothing selected → byte-identical
    // behaviour" guarantee and silently disable
    // FitnessBikeDefinition.trainerReportsNoCadence's cadence-less-trainer
    // fallback (see that getter's doc comment for the full mechanism).
    // Calling this only when there is an actual reading to seed leaves a
    // no-external-source rider's fresh FBD completely untouched, while still
    // fixing the same drop as heart rate: an already-flowing external
    // cadence/power source no longer sits unseeded on a fresh FBD until the
    // hub's resolved value next happens to change.
    final resolvedCadence = core.sensors.resolved(SensorQuantity.cadence).value;
    if (resolvedCadence != null) def.setExternalCadence(resolvedCadence);
    final resolvedPower = core.sensors.resolved(SensorQuantity.power).value;
    if (resolvedPower != null) def.setExternalPower(resolvedPower);
    // The control-protocol override lives on the definition, and every
    // connect (and every proxy→VS switch) builds a fresh one — so re-applying
    // it belongs here, in the single funnel all three rebuild paths share,
    // rather than in [applyTrainerSettings] alone: switchRetrofitMode rebuilds
    // the FBD without ever calling that. Without this the rider's choice
    // silently reverts to auto on the next reconnect, on the very trainer they
    // had to override because auto talks to it over the wrong wire.
    //
    // An unrecognised stored name parses to null (auto), and
    // setControlProtocolOverride ignores anything this trainer can't carry, so
    // a stale pref can never strand the trainer on a dead write path.
    final storedProtocol = core.settings.getControlProtocolOverride(trainerKey);
    def.setControlProtocolOverride(TrainerControlProtocol.values.asNameMap()[storedProtocol]);

    _wireGearEchoLog(def);
    _wireSimRefusalLog(def);
    _wireForeignControllerWarning(def);
    _wireChainHintLog(def);
  }

  /// Puts this trainer back in the gear it was left in, and keeps
  /// [_lastGearByTrainer] current from there.
  ///
  /// Runs after the gear count and ratios are seeded, so the remembered gear is
  /// clamped against the table the rider configured rather than the one they had
  /// when they last rode. Idempotent per definition for the same reason
  /// [_wireGearEchoLog] is: [applyTrainerSettings] re-seeds an existing
  /// definition on every settings change.
  void _restoreAndTrackGear(FitnessBikeDefinition def) {
    if (identical(_gearTrackedDef, def)) return;
    final previous = _gearTrackListener;
    if (previous != null) {
      _gearTrackedDef?.currentGear.removeListener(previous);
    }
    final remembered = _lastGearByTrainer[trainerKey];
    if (remembered != null) {
      def.setTargetGear(remembered.clamp(1, def.maxGear));
    }
    void onGear() => _lastGearByTrainer[trainerKey] = def.currentGear.value;
    def.currentGear.addListener(onGear);
    _gearTrackedDef = def;
    _gearTrackListener = onGear;
  }

  FitnessBikeDefinition? _gearTrackedDef;
  VoidCallback? _gearTrackListener;

  /// The definition [_gearEchoLogListener] is attached to, and the listener
  /// itself — so re-seeding can't stack a second one on the same notifier.
  FitnessBikeDefinition? _gearEchoLoggedDef;
  VoidCallback? _gearEchoLogListener;

  /// Puts the gear-echo verdict in the support log for every rider: the
  /// definition's own logging only reaches debug consoles and beta traces, and
  /// "why is proto=ftms on a native trainer" is the first question on any
  /// shifting report.
  ///
  /// Idempotent per definition. [_seedFitnessBikeDefinition] is not only a
  /// connect-time path — [applyTrainerSettings] re-seeds the *existing*
  /// definition on every settings change — so a plain `addListener` there
  /// accumulated one listener per seed, and a single verdict then fanned out
  /// into that many identical notifications. A real bundle showed five.
  void _wireGearEchoLog(FitnessBikeDefinition def) {
    if (identical(_gearEchoLoggedDef, def)) return;
    final previous = _gearEchoLogListener;
    if (previous != null) {
      // Safe on a disposed notifier by contract, and the definition we are
      // moving off may well have been disposed with the last connection.
      _gearEchoLoggedDef?.gearEchoVerdict.removeListener(previous);
    }
    void onVerdict() {
      final verdict = def.gearEchoVerdict.value;
      if (verdict == null) return;
      core.connection.signalNotification(
        LogNotification(switch (verdict) {
          ZwiftGearEchoVerdict.fellBackToFtms =>
            '${scanResult.name}: trainer did not acknowledge gear changes — virtual shifting now delivered over FTMS',
          ZwiftGearEchoVerdict.noFtmsToFallBackTo =>
            '${scanResult.name}: trainer did not acknowledge gear changes and has no FTMS control point to fall back to',
          ZwiftGearEchoVerdict.riderOverrideKept =>
            '${scanResult.name}: trainer did not acknowledge gear changes — keeping the manually chosen control protocol',
        }),
      );
    }

    def.gearEchoVerdict.addListener(onVerdict);
    _gearEchoLoggedDef = def;
    _gearEchoLogListener = onVerdict;
  }

  /// Same idempotency contract as [_wireGearEchoLog], for the SIM-grade
  /// refusal verdict: a trainer that spends the whole handshake retry budget
  /// refusing Start/Resume ACKs every grade write and applies none, so the
  /// definition switches itself to Target Power — and the support log has to
  /// say so, or "vsMode says power but I picked Track Resistance" becomes the
  /// next unanswerable report.
  FitnessBikeDefinition? _simRefusalLoggedDef;
  VoidCallback? _simRefusalLogListener;

  void _wireSimRefusalLog(FitnessBikeDefinition def) {
    if (identical(_simRefusalLoggedDef, def)) return;
    final previous = _simRefusalLogListener;
    if (previous != null) {
      _simRefusalLoggedDef?.trackResistanceRefused.removeListener(previous);
    }
    void onRefused() {
      if (!def.trackResistanceRefused.value) return;
      core.connection.signalNotification(
        LogNotification(
          '${scanResult.name}: trainer refuses to start grade simulation — '
          'virtual shifting switched to Target Power',
        ),
      );
    }

    def.trackResistanceRefused.addListener(onRefused);
    _simRefusalLoggedDef = def;
    _simRefusalLogListener = onRefused;
  }

  /// Same idempotency contract as [_wireGearEchoLog], for the second-controller
  /// verdict: the trainer reports grade/power changes BikeControl never sent,
  /// which is what a rider who picked the real trainer in MyWhoosh (instead of
  /// BikeControl's virtual one) looks like from here.
  FitnessBikeDefinition? _foreignCtlDef;
  VoidCallback? _foreignCtlListener;

  void _wireForeignControllerWarning(FitnessBikeDefinition def) {
    if (identical(_foreignCtlDef, def)) return;
    final previous = _foreignCtlListener;
    if (previous != null) {
      _foreignCtlDef?.foreignControllerSuspected.removeListener(previous);
    }
    void onSuspected() {
      if (!def.foreignControllerSuspected.value) {
        _clearTrainerConnectedTwice();
        return;
      }
      final notice = TrainerConnectedTwice(
        trainerId: scanResult.deviceId,
        trainerName: scanResult.name ?? AppLocalizations.current.trainerConnectedTwiceYourTrainer,
        // Same fallback as the onboarding guides: the bridge's default name.
        bridgeName: bridgeAdvertisementName() ?? '${scanResult.name ?? ''} - BikeControl',
        appName: core.settings.getTrainerApp()?.name,
      );
      trainerConnectedTwiceNotice.value = notice;
      final body = trainerConnectedTwiceBody(notice);
      core.connection.signalNotification(LogNotification('$trainerConnectedTwiceTitle — $body'));
      // The home banner stays until it is fixed, but the trainer app is in
      // front (MyWhoosh usually fullscreen), so raise a system notification too.
      core.flutterLocalNotificationsPlugin.show(
        id: 1342,
        title: trainerConnectedTwiceTitle,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails('TrainerConnectedTwice', trainerConnectedTwiceTitle),
          iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true),
          macOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true),
        ),
      );
    }

    def.foreignControllerSuspected.addListener(onSuspected);
    _foreignCtlDef = def;
    _foreignCtlListener = onSuspected;
  }

  /// Drops the home banner if this trainer raised it.
  void _clearTrainerConnectedTwice() {
    if (trainerConnectedTwiceNotice.value?.trainerId == scanResult.deviceId) {
      trainerConnectedTwiceNotice.value = null;
    }
  }

  /// Same idempotency contract as [_wireGearEchoLog], for the chain-position
  /// hint: the first time it shows on a definition (one per connection) goes
  /// in the support log, so a "shifts barely felt" report says where the real
  /// chain was.
  FitnessBikeDefinition? _chainHintLoggedDef;
  VoidCallback? _chainHintLogListener;

  void _wireChainHintLog(FitnessBikeDefinition def) {
    if (identical(_chainHintLoggedDef, def)) return;
    final previous = _chainHintLogListener;
    if (previous != null) {
      _chainHintLoggedDef?.chainPositionHint.removeListener(previous);
    }
    var logged = false;
    void onHint() {
      final hint = def.chainPositionHint.value;
      if (logged || hint == ChainPositionHint.none) return;
      logged = true;
      final side = hint == ChainPositionHint.veryBigGear ? 'very big' : 'very small';
      final ratio = def.estimatedChainRatio.value?.toStringAsFixed(1) ?? '?';
      core.connection.signalNotification(
        LogNotification(
          '${scanResult.name}: the real chain on the trainer is on a $side gear (ratio about $ratio), '
          'asked the rider to move it to a middle gear',
        ),
      );
    }

    def.chainPositionHint.addListener(onHint);
    _chainHintLoggedDef = def;
    _chainHintLogListener = onHint;
  }

  /// Is the connected trainer reporting any sign of riding right now? Used to
  /// gate the bridge-usage tracker so coast / paused minutes don't burn the
  /// non-Pro daily budget. Any of cadence, speed or power being non-zero is
  /// enough; null values (no trainer notification yet) count as idle.
  bool _isTrainerActive() {
    final fbd = _currentFbd;
    if (fbd == null) return false;
    if ((fbd.cadenceRpm.value ?? 0) > 0) return true;
    if ((fbd.speedKph.value ?? 0) > 0) return true;
    if ((fbd.powerW.value ?? 0) > 0) return true;
    return false;
  }

  static IconData _iconFor(BleDevice scanResult) {
    final services = scanResult.services.map((s) => s.toLowerCase()).toSet();

    if (services.contains(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID.toLowerCase())) {
      return LucideIcons.bike;
    }
    if (services.contains(FitnessBikeDefinition.CYCLING_POWER_SERVICE_UUID.toLowerCase())) {
      return LucideIcons.zap;
    }
    if (services.contains(FitnessBikeDefinition.HEART_RATE_MEASUREMENT_UUID.toLowerCase())) {
      return LucideIcons.heart;
    }
    return LucideIcons.bike;
  }

  @override
  Future<void> handleServices(List<BleService> services) async {
    final fbd = _buildDefinitions(services);

    final mode = _retrofitModeN.value;

    try {
      if (mode == RetrofitMode.proxy) {
        await _proxyEmulator.attachDefinition(_proxyDef!);
        _proxyEmulator.bareShortServiceUuids = _bareShortServiceUuids;
        await _proxyEmulator.startServer(
          mode: RetrofitMode.proxy,
          mdnsTxtBuilder: trainerMdnsTxt,
        );
      } else {
        // VS modes (wifi / bluetooth): the FBD lives in the shared ftmsEmulator.
        ftmsEmulator.shouldAdvertise = () => !_isBridgeTrialOver;
        ftmsEmulator.deviceName = () => scanResult.name;
        ftmsEmulator.advertisementNameOverride = bridgeAdvertisementName;
        ftmsEmulator.forceIPv4 = rouvyNeedsIPv4;
        ftmsEmulator.bareShortServiceUuids = _bareShortServiceUuids;
        _fbd = fbd;
        _currentFbd = fbd;
        await ftmsEmulator.attachDefinition(_fbd!);
        if (_attachesZwiftController) {
          await ftmsEmulator.attachDefinition(_zwiftControllerEmulator!);
        }
        await ftmsEmulator.startServer(
          mode: mode,
          mdnsTxtBuilder: trainerMdnsTxt,
        );
        refreshTrainerOnBridge();
      }

      applyTrainerSettings();
      // Read the trainer's FTMS Feature map proactively so the UI can gate
      // virtual-shifting options and the feedback payload can report it. Runs
      // off the critical path — failures just leave trainerFeature null.
      final def = emulator.fitnessBike;
      if (def != null) unawaited(def.probeTrainerFeatures());
      onChange.value = 'Connected to ${scanResult.name}';

      if (_isBridgeTrialOver) {
        _announceBridgeTrialOver(midRide: false);
      }
    } catch (e, s) {
      recordError(e, s, context: 'Emulator start');
      // A refused Bluetooth permission is the rider's to fix, not a crash:
      // say what to do, not the raw exception.
      final message = e is BluetoothPeripheralUnauthorizedException
          ? AppLocalizations.current.bridgeBluetoothPermissionMissing(scanResult.name ?? toString())
          : 'Failed to start emulator: $e';
      core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_ERROR, message));
      onChange.value = message;
      if (mode == RetrofitMode.proxy) {
        if (_proxyDef != null) {
          await _detachLogged(_proxyEmulator.detachDefinition(_proxyDef!), 'detach proxy def after start failure');
        }
        await _proxyEmulator.stop();
      } else if (_fbd != null) {
        await _releaseFbd('detach FBD after start failure');
        await _stopFtmsEmulatorIfUnused();
      }
      disconnect();
    }
  }

  /// Push persisted user settings (bike/rider weight, grade smoothing, VS mode)
  /// onto the active FitnessBikeDefinition so the physics calc uses them even
  /// when the user never opens the details page. No-op for ProxyBikeDefinition
  /// (those settings don't apply) and for WiFi modes whose definition is
  /// created lazily per TCP client — the details page rehydrates on mount.
  String get trainerKey => scanResult.name ?? scanResult.deviceId;

  /// What [Connection.twinOf] compares: the physical trainer behind this
  /// entry, whichever transport found it. Usually the [trainerKey] itself;
  /// Elite advertises only the model over Bluetooth ("RIVO") but brand,
  /// model, serial and a trailing W over DirCon ("ELITE RIVO 00016 W"), so
  /// that form is cut back to the model.
  String get twinKey {
    final name = scanResult.name;
    if (name == null) return scanResult.deviceId;
    final normalized = name.toUpperCase().replaceAll(RegExp(r'[-_\s]+'), ' ').trim();
    return _eliteDirconName.firstMatch(normalized)?.group(1) ?? normalized;
  }

  static final _eliteDirconName = RegExp(r'^ELITE (.+) \d+ W$');

  /// Whether the underlying device looks like a smart trainer (FTMS-capable
  /// or FE-C-over-BLE). Power-meter-only or HR-only devices have no trainer
  /// commands to drive, so Virtual Shifting is meaningless for them — they
  /// stay on Proxy.
  bool get isSmartTrainer => scanResult.services.any((s) {
    final lower = s.toLowerCase();
    return lower == FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID.toLowerCase() ||
        lower == FitnessBikeDefinition.FEC_BLE_SERVICE_UUID.toLowerCase();
  });

  /// Default connect mode when the user hasn't explicitly picked one. Smart
  /// trainers default to Virtual Shifting (transport resolved from the
  /// active Trainer Connection Settings); other devices fall back to Proxy.
  /// When VS is the conceptual default but no transport is enabled in
  /// Connection Settings, falls through to Proxy so the device still works.
  RetrofitMode get defaultRetrofitMode {
    if (!isSmartTrainer) return RetrofitMode.proxy;
    final transport = core.logic.preferredBridgeTransport(core.logic.enabledTrainerConnections);
    return switch (transport) {
      TrainerConnectionType.bluetooth => RetrofitMode.bluetooth,
      TrainerConnectionType.wifi => RetrofitMode.wifi,
      null => RetrofitMode.wifi,
    };
  }

  /// Whether [app] can find a trainer over WiFi at all — the Virtual Shifting
  /// WiFi bridge or WiFi Proxy. False for apps that pair trainers over
  /// Bluetooth only (e.g. Biketerra); true when no app is picked yet.
  static bool appTakesTrainerOverWifi(SupportedApp? app) {
    if (app != null && browserExtensionCarriesBridge(app)) return true;
    final transports = app?.virtualShiftingTransports;
    return transports == null || transports.isEmpty || transports.contains(TrainerConnectionType.wifi);
  }

  /// The rider's saved mode for this trainer, else [defaultRetrofitMode] —
  /// before the same-device rule below. A WiFi mode the selected trainer app
  /// can't find (WiFi bridge or Proxy for a Bluetooth-only app) starts as
  /// Virtual Shifting over Bluetooth instead; a non-trainer keeps Proxy, as
  /// it has nothing else to offer.
  RetrofitMode get _storedRetrofitMode {
    final stored = core.settings.getRetrofitMode(trainerKey, fallback: defaultRetrofitMode);
    if (appTakesTrainerOverWifi(core.settings.getTrainerApp())) return stored;
    return switch (stored) {
      RetrofitMode.wifi => RetrofitMode.bluetooth,
      RetrofitMode.proxy when isSmartTrainer => RetrofitMode.bluetooth,
      _ => stored,
    };
  }

  /// Whether [savedRetrofitMode] is folding a Bluetooth resolution into WiFi
  /// because the trainer app runs on this same device ([Target.thisDevice]).
  /// A Bluetooth bridge can never be found from the device advertising it: a
  /// BLE peripheral is invisible to a central on the same adapter. The
  /// connection card shows its same-device note exactly when this is true.
  bool get sameDeviceFoldsBluetooth =>
      _storedRetrofitMode == RetrofitMode.bluetooth && core.settings.getLastTarget() == Target.thisDevice;

  /// The mode a fresh connect starts in: [_storedRetrofitMode], with Bluetooth
  /// folded into WiFi on a same-device setup ([sameDeviceFoldsBluetooth]).
  ///
  /// Nothing is rewritten here — the auto-connect path starts over WiFi and
  /// leaves the setting alone; only a connect from the picker persists the
  /// transport it actually used. Shared by the auto-connect path and the
  /// connection card so neither can start a transport the other would not
  /// offer.
  RetrofitMode get savedRetrofitMode => sameDeviceFoldsBluetooth ? RetrofitMode.wifi : _storedRetrofitMode;

  void applyTrainerSettings() {
    // This device's own FBD first, for the same reason describeProxyDevice
    // prefers it: [emulator] is contextual (proxy vs. the *shared* global
    // ftmsEmulator) so `emulator.fitnessBike` is `firstOfType` across every
    // VS trainer in the composite — with two trainers bridged it can hand back
    // the other one's definition and seed it with this trainer's settings.
    // [fitnessBike] is null in proxy mode, which keeps the documented no-op.
    final def = fitnessBike ?? emulator.fitnessBike;
    if (def == null) return;
    _seedFitnessBikeDefinition(def);
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    // The shared emulator can bridge a second trainer; its definition must not
    // ingest this trainer's frames. [fitnessBike] is null in proxy mode.
    emulator.processCharacteristic(characteristic, bytes, from: fitnessBike);
    _watchForSilence();
  }

  late final TrainerSilenceWatch _silenceWatch = TrainerSilenceWatch(
    onSilent: () => unawaited(_onTrainerSilent()),
  );

  /// Whether a silent trainer may be dropped and rediscovered. Not for a role
  /// that rides on another device's link and cannot close it.
  @protected
  bool get recoversFromSilence => true;

  /// Called after every frame. Reads the trainer's own numbers, not those of
  /// a separately picked power meter or cadence sensor.
  void _watchForSilence() {
    final fbd = fitnessBike;
    if (fbd == null || !recoversFromSilence) {
      _silenceWatch.reset();
      return;
    }
    final cadence = fbd.trainerOwnCadenceRpm;
    _silenceWatch.frame(moving: (fbd.trainerOwnPowerW ?? 0) > 0 && (cadence == null || cadence > 0));
  }

  /// The rider was pedalling and the trainer stopped sending, without a
  /// disconnect. Handled as the drop it amounts to: teardown stops the old
  /// power going to the trainer app, rediscovery reconnects.
  Future<void> _onTrainerSilent() async {
    if (!isConnected || fitnessBike == null) return;
    Logger.event(
      '$trainerKey: nothing received for ${_silenceWatch.silentTicks} s while pedalling, though still connected',
    );
    await _probeSilentTrainer();
    // The trainer may have come back, or been disconnected, meanwhile.
    if (!_silenceWatch.isSilent || !isConnected || fitnessBike == null) return;
    Logger.event('$trainerKey: reconnecting the silent trainer');
    isConnected = false;
    _announceUpstreamDropped();
    try {
      await core.connection.disconnect(this, forget: false, persistForget: false, dropped: true);
    } catch (e, s) {
      recordError(e, s, context: 'ProxyDevice.silentTrainer');
      // The link refused to close cleanly. Still take this entry off the list,
      // or rediscovery would never connect the trainer again.
      try {
        await core.connection.disconnect(this, forget: false, persistForget: false);
      } catch (e, s) {
        recordError(e, s, context: 'ProxyDevice.silentTrainer.fallback');
      }
    }
    if (core.connection.isScanning.value) {
      core.connection.restartBleScan(reason: 'silent trainer: $this');
    } else {
      unawaited(core.connection.performScanning());
    }
  }

  /// For the support log only: does the trainer still answer a read? Tells a
  /// dead link from one that merely stopped delivering notifications.
  Future<void> _probeSilentTrainer() async {
    for (final service in services ?? const <BleService>[]) {
      for (final characteristic in service.characteristics) {
        if (!characteristic.properties.contains(CharacteristicProperty.read)) continue;
        try {
          await readUpstream(service.uuid, characteristic.uuid).timeout(const Duration(seconds: 5));
          Logger.event('$trainerKey: silent trainer still answers a read');
        } catch (e) {
          Logger.event('$trainerKey: silent trainer does not answer a read: $e');
        }
        return;
      }
    }
  }

  @override
  Widget? nameBadge(BuildContext context) {
    // The same physical trainer can be discovered over both WiFi (DirCon) and
    // Bluetooth, producing two entries for one trainer. Their names are only
    // *nearly* identical (BLE advertisement name vs DirCon service name), so
    // gating this on an exact-name duplicate missed the confusing case it was
    // meant to solve — every smart trainer carries its transport instead.
    if (!isSmartTrainer) return null;
    return Icon(
      isWifiUpstream ? LucideIcons.wifi : LucideIcons.bluetooth,
      size: 14,
      color: Theme.of(context).colorScheme.mutedForeground,
    );
  }

  @override
  List<Widget> showMetaInformation(BuildContext context, {required bool showFull}) {
    if (isConnected) {
      final units = unitSystemOf(context);
      if (screenshotMode) {
        final parts = <Widget>[];
        _addMetric(parts, context, 250, 'W', LucideIcons.zap);
        _addMetric(parts, context, 133, 'bpm', LucideIcons.heart);
        _addMetric(parts, context, 90, 'rpm', LucideIcons.rotateCw);
        _addMetric(parts, context, units.fromKph(40).round(), units.speedSymbol, LucideIcons.gauge);
        return parts;
      }
      return [
        ValueListenableBuilder<String>(
          valueListenable: emulator.data,
          builder: (context, value, _) {
            if (value.isEmpty) return Text(AppLocalizations.of(context).waitingForConnection).xSmall.muted;
            final proxyDef = emulator.composite.firstOfType<ProxyBikeDefinition>();
            final fitnessDef = emulator.fitnessBike;
            final parts = <Widget>[];
            if (proxyDef != null) {
              if (isWifiUpstream) {
                _addTextMetric(parts, context, AppLocalizations.of(context).connectionWifi, LucideIcons.wifi);
              }
              _addMetric(parts, context, proxyDef.powerW.value, 'W', LucideIcons.zap);
              _addMetric(parts, context, proxyDef.heartRateBpm.value, 'bpm', LucideIcons.heart);
              _addMetric(parts, context, proxyDef.cadenceRpm.value, 'rpm', LucideIcons.rotateCw);
              final speed = proxyDef.speedKph.value;
              if (speed != null) {
                _addMetric(parts, context, units.fromKph(speed).round(), units.speedSymbol, LucideIcons.gauge);
              }
            } else if (fitnessDef != null) {
              if (isWifiUpstream) {
                _addTextMetric(parts, context, AppLocalizations.of(context).connectionWifi, LucideIcons.wifi);
              }
              _addMetric(parts, context, fitnessDef.powerW.value, 'W', LucideIcons.zap);
              _addMetric(parts, context, fitnessDef.heartRateBpm.value, 'bpm', LucideIcons.heart);
              _addMetric(parts, context, fitnessDef.cadenceRpm.value, 'rpm', LucideIcons.rotateCw);
              final speed = fitnessDef.speedKph.value;
              if (speed != null) {
                _addMetric(parts, context, units.fromKph(speed).round(), units.speedSymbol, LucideIcons.gauge);
              }
              // Gear (sim / VS mode) or ERG target wattage (erg mode).
              if (fitnessDef.trainerMode.value == TrainerMode.ergMode) {
                final watts = fitnessDef.ergTargetPower.value;
                if (watts != null) {
                  _addTextMetric(
                    parts,
                    context,
                    'ERG ${formatErgTarget(watts, percent: fitnessDef.ergPercentOf(watts))}',
                    LucideIcons.target,
                  );
                }
              } else {
                _addTextMetric(
                  parts,
                  context,
                  'Gear ${formatGearReadout(currentGear: fitnessDef.currentGear.value, maxGear: fitnessDef.maxGear, frontShiftEnabled: fitnessDef.frontShiftEnabled, frontPosition: fitnessDef.frontPosition)}',
                  LucideIcons.settings2,
                );
              }
            }
            if (parts.isEmpty) return const SizedBox.shrink();
            return Wrap(
              spacing: 12,
              runSpacing: 4,
              children: parts,
            );
          },
        ),
      ];
    }
    // The other-transport entry of a trainer that is already held: the pitch
    // below would sell features the live sibling is delivering right now.
    // Say what this entry is instead, and what a tap does.
    final twin = twinSubtitle(AppLocalizations.of(context));
    if (twin != null) {
      return [
        Text(twin, style: context.typography.caption.copyWith(color: Theme.of(context).colorScheme.mutedForeground)),
      ];
    }
    return [buildFeatureList(context)];
  }

  /// What bridging this trainer would buy the rider — virtual shifting, gear
  /// tuning, control from their own controller. Public because the home
  /// chain shows it too: a trainer that has never been connected is exactly
  /// the rider who has not seen any of this yet.
  Widget buildFeatureList(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = context.typography.caption.copyWith(color: cs.mutedForeground);

    final services = scanResult.services.map((s) => s.toLowerCase()).toSet();
    final hasZwiftAdv = services.contains(ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID.toLowerCase());
    final controller = core.connection.controllerDevices.firstOrNull;
    final supportsWifiProxy = services.contains(FitnessBikeDefinition.CYCLING_POWER_SERVICE_UUID.toLowerCase());

    final l10n = AppLocalizations.of(context);
    final features = <(IconData, String)>[
      if (!hasZwiftAdv) (LucideIcons.sparkles, l10n.proxyFeatureAddVirtualShifting),
      (LucideIcons.slidersHorizontal, l10n.proxyFeatureAdjustGears),
      if (controller != null) (LucideIcons.gamepad2, l10n.proxyFeatureDirectControl(controller.name)),
      (LucideIcons.circleDot, l10n.proxyFeatureMiniWorkout),
      if (supportsWifiProxy) (LucideIcons.wifi, l10n.proxyFeatureWifiProxy),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l10n.proxyConnectFor(name), style: muted),
        const Gap(2),
        for (final (icon, label) in features)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Gap(4),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, size: 11, color: cs.mutedForeground),
                ),
                const Gap(6),
                Flexible(child: Text(label, style: muted)),
              ],
            ),
          ),
      ],
    );
  }

  void _addMetric(List<Widget> parts, BuildContext context, int? value, String unit, IconData icon) {
    if (value == null) return;
    _addTextMetric(parts, context, '$value $unit', icon);
  }

  void _addTextMetric(List<Widget> parts, BuildContext context, String text, IconData icon) {
    parts.add(
      Container(
        constraints: const BoxConstraints(minWidth: 42),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(icon, size: 12, color: Theme.of(context).colorScheme.mutedForeground),
            Text(
              text,
              style: context.typography.caption.copyWith(
                color: Theme.of(context).colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Steps the ERG target via [ErgPowerStepping]: an unchanged target (unknown
  /// baseline or manual-range boundary) is Ignored — handled internally, shows
  /// what happened, never forwarded to the app — and never yanks a >500 W
  /// game-set target down.
  /// A Shift Up/Down's gears per press, from its stored [value] (none is one).
  static int _gears(int? value) => (value ?? 1).clamp(1, KeyPair.gearsPerPressOptions.last);

  /// Moves [gears] gears in one go: a single resistance change, clamped to
  /// the drivetrain's range. Whether the gear changed.
  static bool _shift(FitnessBikeDefinition def, {required bool up, required int gears, required bool keepErg}) {
    if (gears == 1) return up ? def.shiftUp(keepErg: keepErg) : def.shiftDown(keepErg: keepErg);
    return def.setTargetGear(def.currentGear.value + (up ? gears : -gears), keepErg: keepErg);
  }

  /// Steps the manual ERG target [steps] times, as many as a multi-gear
  /// shift moves.
  ActionResult _stepErg(
    FitnessBikeDefinition def,
    AppLocalizations l10n,
    ControllerButton button, {
    required bool up,
    int steps = 1,
  }) {
    int? next;
    for (var i = 0; i < steps; i++) {
      final stepped = def.stepManualErgPower(up: up);
      if (stepped == null) break;
      next = stepped;
    }
    final cue = _reportShift(button, up: up, didChange: next != null);
    if (next != null) {
      return Success(_ergTargetText(def, l10n, next), button: button, shiftCue: cue);
    }
    final current = def.ergTargetPower.value;
    return current == null
        ? Ignored(l10n.trainerErgTargetGameControlled, button: button, shiftCue: cue)
        : Ignored(_ergTargetText(def, l10n, current), button: button, shiftCue: cue);
  }

  /// "ERG target: 213 W", or "ERG target: 85 % (213 W)" in % FTP.
  static String _ergTargetText(FitnessBikeDefinition def, AppLocalizations l10n, int watts) {
    final pct = def.ergPercentOf(watts);
    return pct == null ? l10n.trainerErgTarget(watts) : l10n.trainerErgTargetPercent(pct, watts);
  }

  /// Phone and controller feedback for a shifter press handled here. This is the only place
  /// that knows whether the drivetrain actually moved — the result type
  /// doesn't (a successful VS shift is `Ignored`), so the outcome is reported
  /// explicitly rather than derived by the caller.
  ShiftCue _reportShift(ControllerButton button, {required bool up, required bool didChange}) {
    final source = button.sourceDeviceId;
    unawaited(
      didChange
          ? core.shiftFeedback.shifted(up: up, sourceDeviceId: source)
          : core.shiftFeedback.atLimit(sourceDeviceId: source),
    );
    if (!didChange) return ShiftCue.limit;
    return up ? ShiftCue.up : ShiftCue.down;
  }

  /// The "Zone mode" button: back to SIM while Zone mode holds a limit,
  /// otherwise Zone mode on or off. Pro, and only with a range to hold.
  ActionResult _zoneModeAction(AppLocalizations l10n, ControllerButton button) {
    final zone = core.zoneMode;
    if (zone.status.value.enforcing) {
      zone.release();
      return Success(l10n.zoneAlertBack, button: button);
    }
    if (!zone.proEnabled) return Ignored(l10n.zoneNeedsPro, button: button);
    if (!zone.config.enabled && zone.range == null) {
      return Ignored(
        zone.config.unit.needsFtp && zone.ftpWatts == null ? l10n.zoneNeedsFtp : l10n.zoneNoRange,
        button: button,
      );
    }
    final on = !zone.config.enabled;
    unawaited(zone.setEnabled(on));
    return Success(on ? l10n.zoneActionOn : l10n.zoneActionOff, button: button);
  }

  /// [value] is the number stored with the mapping ([KeyPair.inGameActionValue]),
  /// e.g. the watts of an [InGameAction.ergSetTarget] preset.
  ActionResult handleTrainerAction(ControllerButton button, InGameAction action, {int? value}) {
    final l10n = AppLocalizations.current;
    final def = emulator.fitnessBike;
    if (def == null) {
      // Internal-only diagnostic; not user-visible toast copy.
      return NotHandled('No active FitnessBikeDefinition', button: button);
    }
    switch (action) {
      case InGameAction.shiftUp:
        // While Zone mode holds a limit the target is its; a shift moves the
        // gear the rider gets back when it hands back, and the trainer stays
        // on the hold.
        final zoneHolds = core.zoneMode.status.value.enforcing;
        if (def.trainerMode.value == TrainerMode.ergMode && !zoneHolds) {
          return _stepErg(def, l10n, button, up: true, steps: _gears(value));
        } else {
          final didChange = _shift(def, up: true, gears: _gears(value), keepErg: zoneHolds);
          final cue = _reportShift(button, up: true, didChange: didChange);
          if (!didChange && def.trainerGearsInEffect.value) {
            return Ignored(l10n.trainerShiftsByItself, button: button, shiftCue: cue);
          }
          return didChange
              ? Ignored(l10n.trainerShiftedUp(def.currentGear.value), button: button, shiftCue: cue)
              : Ignored(l10n.trainerAlreadyHighestGear, button: button, shiftCue: cue);
        }
      case InGameAction.shiftDown:
        final zoneHolds = core.zoneMode.status.value.enforcing;
        if (def.trainerMode.value == TrainerMode.ergMode && !zoneHolds) {
          return _stepErg(def, l10n, button, up: false, steps: _gears(value));
        } else {
          final didChange = _shift(def, up: false, gears: _gears(value), keepErg: zoneHolds);
          final cue = _reportShift(button, up: false, didChange: didChange);
          if (!didChange && def.trainerGearsInEffect.value) {
            return Ignored(l10n.trainerShiftsByItself, button: button, shiftCue: cue);
          }
          return didChange
              ? Ignored(l10n.trainerShiftedDown(def.currentGear.value), button: button, shiftCue: cue)
              : Ignored(l10n.trainerAlreadyLowestGear, button: button, shiftCue: cue);
        }
      case InGameAction.trainerSwitchMode when core.zoneMode.status.value.enforcing:
        // The ERG is Zone mode's: hand it back like Back to SIM does.
        core.zoneMode.release();
        return Success(l10n.zoneAlertBack, button: button);
      case InGameAction.zoneMode:
        return _zoneModeAction(l10n, button);
      case InGameAction.trainerSwitchMode:
        if (def.trainerMode.value == TrainerMode.ergMode) {
          def.exitErgMode();
          return Success(l10n.trainerSwitchedToSim, button: button);
        } else {
          final target = def.enterManualErg();
          final pct = def.ergPercentOf(target);
          return Success(
            pct == null ? l10n.trainerSwitchedToErg(target) : l10n.trainerSwitchedToErgPercent(pct, target),
            button: button,
          );
        }
      case InGameAction.trainerIntensityUp || InGameAction.trainerIntensityDown
          when core.zoneMode.status.value.enforcing:
        // The target is Zone mode's until it hands back.
        return Ignored(l10n.zoneHoldsTarget, button: button);
      case InGameAction.ergSetTarget when core.zoneMode.status.value.enforcing:
        return Ignored(l10n.zoneHoldsTarget, button: button);
      case InGameAction.ergSetTarget:
        if (value == null) {
          // Internal-only diagnostic; the Button Edit dialog always stores watts.
          return Ignored('ERG target preset without watts', button: button);
        }
        if (def.trainerMode.value == TrainerMode.ergMode && !def.isManualErg) {
          // The trainer app's workout owns this target; a preset would fight it.
          return Ignored(l10n.trainerErgTargetGameControlled, button: button);
        }
        final previous = def.ergTargetPower.value;
        final target = def.setManualErgTarget(value);
        final cue = previous != null && previous != target
            ? _reportShift(button, up: target > previous, didChange: true)
            : null;
        return Success(_ergTargetText(def, l10n, target), button: button, shiftCue: cue);
      case InGameAction.ergSetTargetPct when core.zoneMode.status.value.enforcing:
        return Ignored(l10n.zoneHoldsTarget, button: button);
      case InGameAction.ergSetTargetPct:
        if (value == null) {
          return Ignored('ERG target preset without percent', button: button);
        }
        if (def.trainerMode.value == TrainerMode.ergMode && !def.isManualErg) {
          return Ignored(l10n.trainerErgTargetGameControlled, button: button);
        }
        final previousW = def.ergTargetPower.value;
        final targetW = def.setManualErgTargetPercent(value);
        if (targetW == null) return Ignored(l10n.ergPresetNeedsFtp, button: button);
        final cue = previousW != null && previousW != targetW
            ? _reportShift(button, up: targetW > previousW, didChange: true)
            : null;
        return Success(l10n.trainerErgTargetPercent(value, targetW), button: button, shiftCue: cue);
      case InGameAction.trainerIntensityUp:
        def.adjustIntensity(0.05);
        return Success(l10n.trainerIntensityIncreased, button: button);
      case InGameAction.trainerIntensityDown:
        def.adjustIntensity(-0.05);
        return Success(l10n.trainerIntensityDecreased, button: button);
      case InGameAction.frontShift:
        // During a Zone mode hold the ring moves for the hand-back, like a
        // rear shift does.
        final zoneHolds = core.zoneMode.status.value.enforcing;
        if (def.trainerMode.value == TrainerMode.ergMode && !zoneHolds) {
          return Ignored(l10n.trainerFrontShiftUnavailable, button: button);
        }
        if (!def.frontShiftEnabled) {
          return Ignored(l10n.trainerFrontShiftNotEnabled, button: button);
        }
        final didToggle = def.toggleFrontChainring(keepErg: zoneHolds);
        if (!didToggle) {
          return Ignored(l10n.trainerFrontShiftUnavailable, button: button);
        }
        return Success(
          switch (def.frontRing.value) {
            FrontRing.small => l10n.trainerFrontShiftedSmall,
            FrontRing.middle => l10n.trainerFrontShiftedMiddle,
            FrontRing.large => l10n.trainerFrontShiftedLarge,
          },
          button: button,
        );
      default:
        return NotHandled('', button: button);
    }
  }

  /// Whether the auto-connect path is allowed to start this device on its own
  /// (scan-time / app-launch). Requires an explicit prior connect intent
  /// (`getAutoConnect`) — tapping Connect once is the whole consent story now
  /// that the virtual-shifting takeover dialog is gone.
  ///
  /// Never while the trainer's other-transport entry ([Connection.twinOf])
  /// holds it: the consent is stored under the shared [trainerKey], so it
  /// covers both entries, and honouring it twice opened two upstream paths to
  /// one trainer that fought over resistance. Read live rather than parked in
  /// a cooldown — the twin may hold the trainer for the whole ride.
  ///
  /// Nor while the rider uses the other path ([upstreamRemembered]): on
  /// launch the Bluetooth scan finds a trainer long before mDNS does, so no
  /// twin holds it yet and the shared consent alone brought up the path the
  /// rider does not use. Unless that path turned out not to be there
  /// ([rememberedPathUnavailable]).
  @override
  bool get shouldAutoConnect =>
      core.settings.getAutoConnect(trainerKey) &&
      !twinHoldsTrainer &&
      (upstreamRemembered != false || rememberedPathUnavailable);

  /// Set by [Connection] once the path the rider uses has had its time to
  /// turn up and did not, or gave up connecting: this entry then comes up in
  /// its place for this session, so the trainer is not left disconnected.
  bool rememberedPathUnavailable = false;

  /// Whether this entry's path is the one the rider reaches the trainer over:
  /// null when none is remembered yet, false when it is the other transport.
  bool? get upstreamRemembered {
    final remembered = core.settings.getTrainerUpstream(trainerKey);
    if (remembered == null) return null;
    return remembered == (isWifiUpstream ? 'wifi' : 'bluetooth');
  }

  /// A trainer the trainer app already holds (Windows: service discovery
  /// fails with AccessDenied while MyWhoosh is connected) fails every
  /// connect, and each failure re-adds it on the next advertisement. Without
  /// a cap that looped about once a second, with two toasts per round. Gives
  /// up after three, then retries quietly after the cooldown; the rider's
  /// auto-connect choice stays, and Reconnect or picking it by hand bypasses
  /// the cap.
  @override
  int get maxAutoConnectAttempts => 3;

  @override
  String? get connectionGuidance => AppLocalizations.current.trainerConnectGuidance;

  /// True while this entry holds the trainer: the upstream link is up, the
  /// bridge is running for it, or a connect is in flight.
  bool get isConnectedOrConnecting => isConnected || isStarting.value || isBridged;

  /// Whether the same trainer is currently held through its other-transport
  /// entry (see [Connection.twinOf]).
  bool get twinHoldsTrainer => core.connection.twinOf(this)?.isConnectedOrConnecting ?? false;

  /// Whether a different trainer (not this one's twin) is connected or
  /// connecting. The bridge serves one trainer and the Ride page shows one, so
  /// a second remembered trainer must not come up beside it on its own.
  bool get otherTrainerHoldsBridge => core.connection.proxyDevices.any(
    (p) => !identical(p, this) && p.twinKey != twinKey && p.isConnectedOrConnecting,
  );

  /// The list subtitle for this entry while its twin holds the trainer: this
  /// is not a second trainer, and connecting here switches paths (see
  /// [Connection.connectDevice]). Names this entry's own transport — the row
  /// already carries that transport's badge ([nameBadge]), and "this path" is
  /// what a tap switches to. Null when the trainer is not held through its
  /// twin, or this entry holds it itself.
  String? twinSubtitle(AppLocalizations l10n) {
    if (isConnectedOrConnecting) return null;
    final twin = core.connection.twinOf(this);
    if (twin == null || !twin.isConnectedOrConnecting) return null;
    return l10n.trainerTwinSubtitle(isWifiUpstream ? l10n.connectionWifi : l10n.connectionBluetooth);
  }

  @override
  Future<void> connect() async {
    // ProxyDevice intentionally skips the upstream auto-connect — BLE is only
    // opened once the user explicitly starts the emulator via startProxy().
    // If they connected previously and haven't since tapped Disconnect,
    // honour that intent by kicking off startProxy() here (fire-and-forget).
    if (isStarting.value || _proxyEmulator.isStarted.value) return;
    if (!shouldAutoConnect) return;
    setRetrofitMode(savedRetrofitMode);
    await startProxy();
  }

  // ── Upstream seams: route through the TrainerTransport ──────────────────
  // For BLE, BleTrainerTransport performs verbatim the calls BluetoothDevice
  // used to make inline, so behavior is unchanged. For WiFi, the same connect
  // flow (services discovery, device-info reads, handleServices) runs over
  // DirCon.

  @override
  Future<void> connectUpstream() async {
    if (isWifiUpstream) {
      transport.onDisconnected = _onWifiDisconnected;
    }
    await transport.connect();
    _transportNotificationSub?.cancel();
    _transportNotificationSub = transport.notifications.listen((n) {
      processCharacteristic(n.characteristic, n.value).catchError((Object e) {
        core.connection.signalNotification(LogNotification('Error processing DirCon data: $e'));
      });
    });
    if (isWifiUpstream) {
      // No UniversalBle.onConnectionChange for WiFi — flip state ourselves.
      isConnected = true;
      core.connection.signalChange(this);
    }
  }

  @override
  Future<List<BleService>> discoverUpstreamServices() => transport.discoverServices();

  @override
  Future<Uint8List> readUpstream(String serviceUuid, String characteristicUuid) =>
      transport.read(serviceUuid, characteristicUuid);

  @override
  Future<void> disconnectUpstream() => transport.disconnect();

  /// Tears the upstream trainer connection down and brings it back up — the
  /// programmatic twin of picking "No connection" and then the bridge mode
  /// again in the ConnectionCard. A control-protocol change only takes real
  /// effect on a fresh connection: trainers latch their control session to
  /// the protocol that was live at connect time, so the cycle re-runs
  /// discovery, reseeds the definition (re-applying the persisted override)
  /// and performs the new protocol's handshakes from scratch.
  Future<void> reconnectUpstream() async {
    if (!isConnected && !isStartedListenable.value) return;
    await core.connection.disconnect(this, forget: false, persistForget: false, keepInList: true);
    // Every caller fires this from a UI callback nobody awaits, so a failed
    // reconnect (WiFi: the trainer's mDNS name not resolving yet, a socket
    // timeout) must end here — rethrown, it surfaces as an uncaught crash.
    // Connection._connect has already logged it and reset the device; the
    // usual rediscovery brings the trainer back.
    try {
      await core.connection.connectDevice(this);
    } catch (e, s) {
      recordError(e, s, context: 'ProxyDevice.reconnectUpstream');
      core.connection.signalNotification(
        AlertNotification(
          LogLevel.LOGLEVEL_ERROR,
          trainerConnectErrorMessage(AppLocalizations.current, e, toString()),
        ),
      );
      return;
    }
    // connectDevice resolves before discovery finishes on some transports —
    // wait for the rebuilt definition so callers can start using it.
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while ((!isConnected || fitnessBike == null) && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Same key as the notice [Connection] shows for a Bluetooth drop, so a late
  /// disconnect event replaces this one instead of adding a second.
  void _announceUpstreamDropped() => core.connection.signalNotification(
    AlertNotification(
      LogLevel.LOGLEVEL_WARNING,
      '$this ${AppLocalizations.current.disconnected.decapitalize()}',
      replaceKey: AlertNotification.deviceKey(uniqueId),
    ),
  );

  void _onWifiDisconnected() {
    if (!isConnected) return;
    isConnected = false;
    _announceUpstreamDropped();
    unawaited(core.connection.disconnect(this, forget: false, persistForget: false, dropped: true));
    // Mirrors the BLE connectionStream listener: rediscovery re-adds us.
    core.connection.performScanning();
  }

  Future<void> startProxy() async {
    if (trainerConnectGateFor(_retrofitModeN.value) == TrainerConnectGate.goPro) {
      // Proxy mode after the trial period without Pro — silently refuse the
      // connect. The UI Connect buttons surface a Go Pro dialog before ever
      // reaching here; this branch exists as a defensive funnel for the
      // auto-connect path. Clear auto-connect so the scanner doesn't keep
      // re-firing. Virtual shifting passes: it runs on the daily trial, and
      // an already used-up budget is handled once connected
      // ([_syncBridgeTracking]).
      await core.settings.setAutoConnect(trainerKey, false);
      return;
    }
    // A prior in-place disconnect ("No connection") detached the emulator-state
    // bindings; re-establish them before connecting so isStartedListenable /
    // isConnectedListenable mirror this new session. No-op binding refresh on a
    // first connect.
    _rebindEmulatorState();
    isStarting.value = true;
    try {
      await super.connect();
    } finally {
      isStarting.value = false;
    }
  }

  /// Set the retrofit mode for this device. Updates the internal mode notifier,
  /// but does NOT start the emulator — call [startProxy] or [handleServices]
  /// to do that.
  ///
  /// For mode switches on an already-running emulator (e.g. swapping proxy ↔ VS
  /// while connected) use [switchRetrofitMode] instead.
  void setRetrofitMode(RetrofitMode mode) {
    _retrofitModeN.value = mode;
  }

  /// Swap the retrofit transport without tearing down the upstream BLE
  /// connection. For proxy ↔ VS transitions, migrates the definitions between
  /// emulators.
  Future<void> switchRetrofitMode(RetrofitMode next) async {
    final old = _retrofitModeN.value;
    if (old == next) return;

    if (old == RetrofitMode.proxy && next != RetrofitMode.proxy) {
      // proxy → VS: stop per-instance emulator, attach FBD to shared
      if (_proxyDef != null) {
        await _detachLogged(_proxyEmulator.detachDefinition(_proxyDef!), 'detach proxy def on proxy→VS switch');
      }
      await _proxyEmulator.stop();

      // Rebuild FBD for VS mode if services have been discovered.
      if (services != null) {
        _fbd = FitnessBikeDefinition(
          connectedDevice: scanResult,
          connectedDeviceServices: services!,
          data: ftmsEmulator.data,
          shouldAdvertiseZwift: _shouldAdvertiseZwift,
          transport: transport,
        );
        _currentFbd = _fbd;
        _seedFitnessBikeDefinition(_fbd!);
      }

      _retrofitModeN.value = next;
      ftmsEmulator.shouldAdvertise = () => !_isBridgeTrialOver;
      ftmsEmulator.deviceName = () => scanResult.name;
      ftmsEmulator.advertisementNameOverride = bridgeAdvertisementName;
      ftmsEmulator.forceIPv4 = rouvyNeedsIPv4;
      ftmsEmulator.bareShortServiceUuids = _bareShortServiceUuids;
      _bindToActiveEmulator();

      if (_fbd != null) {
        await ftmsEmulator.attachDefinition(_fbd!);
      }

      if (_attachesZwiftController) {
        await ftmsEmulator.attachDefinition(_zwiftControllerEmulator!);
      }

      await ftmsEmulator.startServer(
        mode: next,
        mdnsTxtBuilder: trainerMdnsTxt,
      );
      refreshTrainerOnBridge();
    } else if (old != RetrofitMode.proxy && next == RetrofitMode.proxy) {
      // VS → proxy: detach from shared, start per-instance
      await _releaseFbd('detach FBD on VS→proxy switch');
      await _stopFtmsEmulatorIfUnused();

      // Rebuild proxy def if services have been discovered.
      if (services != null) {
        _proxyDef = ProxyBikeDefinition(
          services: services!,
          device: scanResult,
          data: _proxyEmulator.data,
          transport: transport,
        );
      }

      _retrofitModeN.value = next;
      _bindToActiveEmulator();

      if (_proxyDef != null) {
        await _proxyEmulator.attachDefinition(_proxyDef!);
      }
      _proxyEmulator.bareShortServiceUuids = _bareShortServiceUuids;
      await _proxyEmulator.startServer(
        mode: RetrofitMode.proxy,
        mdnsTxtBuilder: trainerMdnsTxt,
      );
    } else {
      // VS wifi ↔ VS bluetooth: restart the shared emulator with the new mode
      _retrofitModeN.value = next;
      await ftmsEmulator.startServer(
        mode: next,
        mdnsTxtBuilder: trainerMdnsTxt,
      );
    }
  }

  @override
  Future<void> disconnect() async {
    // The warning is about this trainer's connection; it goes with it.
    _clearTrainerConnectedTwice();
    _silenceWatch.reset();
    _transportNotificationSub?.cancel();
    _transportNotificationSub = null;
    transport.onDisconnected = null;
    // Remove listeners from the active emulator before teardown.
    _retrofitModeN.removeListener(_bindToActiveEmulator);
    IAPManager.instance.proChanges.removeListener(_onProChanged);
    final active = _currentlyListening;
    if (active != null) {
      active.isStarted.removeListener(_mirrorIsStarted);
      active.isConnected.removeListener(_mirrorIsConnected);
      active.localAddress.removeListener(_mirrorLocalAddress);
      active.isConnected.removeListener(_syncBridgeTracking);
      _currentlyListening = null;
    }

    _bridgeBudgetSub?.cancel();
    _bridgeBudgetSub = null;
    if (_listensForTrialHeadsUp) {
      _listensForTrialHeadsUp = false;
      core.bridgeUsageTracker.usedTodayListenable.removeListener(_checkTrialHeadsUp);
    }
    core.bridgeUsageTracker.stopSession();
    final gearSync = _gearSyncListener;
    if (gearSync != null) core.shiftingConfigs.removeListener(gearSync);
    _gearSyncListener = null;
    _gearSyncedDef = null;
    _trainerShifterNoticed = false;

    // Detach FBD from shared emulator if we contributed one.
    await _releaseFbd('detach FBD on disconnect');

    if (_zwiftControllerEmulator != null) {
      await _detachLogged(
        ftmsEmulator.detachDefinition(_zwiftControllerEmulator!),
        'detach Zwift controller on disconnect',
      );
      _zwiftControllerEmulator = null;
    }

    // Await the stop so the shared emulator's mDNS/TCP advertising is fully torn
    // down before we report the device disconnected — otherwise a Virtual
    // Shifting → No connection switch can leave BikeControl advertising.
    await _stopFtmsEmulatorIfUnused();

    if (_proxyDef != null) {
      await _detachLogged(_proxyEmulator.detachDefinition(_proxyDef!), 'detach proxy definition on disconnect');
    }

    await _proxyEmulator.stop();

    // The stable wrappers are normally driven by the active emulator's
    // listeners, which we just detached above — so the emulator stops won't
    // propagate. Reset them explicitly so isStartedListenable /
    // isConnectedListenable report the disconnected state. The in-card
    // "No connection" entry disconnects in place (without popping the details
    // page) and relies on this to fall back to the disconnected picker.
    _isStartedN.value = false;
    _isConnectedN.value = false;

    return super.disconnect();
  }
}
