import 'dart:async';
import 'dart:io';

import 'package:bike_control/bluetooth/app_connection_latch.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/bluetooth/devices/cycplus/cycplus_bc2_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_ble_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_mdns_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_steering_angle.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/trainer_connection.dart';
import 'package:bike_control/bluetooth/devices/zwift/ftms_mdns_emulator.dart';
import 'package:bike_control/bluetooth/devices/zwift/rouvy_mdns_emulator.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_emulator.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show ftmsEmulator;
import 'package:bike_control/bluetooth/emulation/emulation_manager.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/bluetooth/remote_keyboard_pairing.dart';
import 'package:bike_control/repositories/remembered_devices_repository.dart';
import 'package:bike_control/bluetooth/remote_pairing.dart';
import 'package:bike_control/utils/demo_mode.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/services/feedback_prompt_service.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_availability.dart';
import 'package:bike_control/services/help_assistant_outcome_tracker.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/services/health/health_workout_channel.dart';
import 'package:bike_control/services/activity_sync/activity_sync_api.dart';
import 'package:bike_control/services/activity_sync/activity_sync_service.dart';
import 'package:bike_control/services/rides/ride_feedback.dart';
import 'package:bike_control/services/rides/ride_preferences.dart';
import 'package:bike_control/services/rides/ride_service.dart';
import 'package:bike_control/services/rides/ride_sources.dart';
import 'package:bike_control/services/screen_recording/screen_recording_service.dart';
import 'package:bike_control/services/obc_haptics/obc_haptics_service.dart';
import 'package:bike_control/services/obc_haptics/phone_haptic_target.dart';
import 'package:bike_control/services/shift_feedback/gamepad_shift_haptics.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/services/shift_feedback/shift_haptics.dart';
import 'package:bike_control/services/shift_feedback/sound_players/shift_sound_player_factory.dart';
import 'package:bike_control/services/sensors/pedalling_simulation.dart';
import 'package:bike_control/services/terrain/manual_terrain.dart';
import 'package:bike_control/utils/keymap/apps/bike_control.dart';
import 'package:bike_control/services/trainer_simulation/trainer_simulation.dart';
import 'package:bike_control/services/sensors/sensor_hub.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/shifting_configs_controller.dart';
import 'package:bike_control/services/workout/trainer_metrics.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/services/zone_mode/zone_mode_engine.dart';
import 'package:bike_control/services/zone_mode/zone_mode_feedback.dart';
import 'package:bike_control/services/workout/workout_repository.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/android_hid_keys.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/remote.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/services/app_switcher.dart';
import 'package:bike_control/services/screen_actions/method_channel_screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:bike_control/widgets/apps/local_tile.dart';
import 'package:dartx/dartx.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:bike_control/utils/auth/account_session.dart';
import 'package:bike_control/utils/auth/fresh_access_token.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart';
import 'package:prop/services/bridge_usage_tracker.dart';
import 'package:prop/utils/network_address.dart' show AdvertisedAddressPicker;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../bluetooth/connection.dart';
import '../bluetooth/devices/mywhoosh/link.dart';
import 'keymap/apps/rouvy.dart';
import 'media_key_handler.dart';
import 'package:bike_control/pages/onboarding/onboarding_trigger.dart';
import 'requirements/local_network.dart';
import 'requirements/multi.dart';
import 'requirements/platform.dart';
import 'package:bike_control/services/sensors/sensor_battery_alerts.dart';

final core = Core();

class Core {
  late BaseActions actionHandler;

  /// HID keys from Android's accessibility service, for every target.
  AndroidHidKeys androidHidKeys = AndroidHidKeys();
  final flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();
  final settings = Settings();
  late final shiftingConfigs = ShiftingConfigsController(settings.prefs);
  late final rememberedDevices = RememberedDevicesRepository(settings.prefs);

  /// Zone mode's settings and live status (SIM with an ERG floor/ceiling).
  late final zoneMode = ZoneModeController(
    () => settings.isInitialized ? settings.prefs : null,
    ftpWatts: () => rides.prefs.ftpWatts,
    proEnabled: () => IAPManager.instance.isProEnabledForCurrentDevice,
  );

  /// Zone mode at work on the trainer BikeControl drives: a trainer in proxy
  /// mode has no fitness bike definition, so it is never touched.
  late final zoneEngine = ZoneModeEngine(
    zoneMode,
    trainer: _zoneTrainer,
    canControl: () => true,
    onStepIn: ZoneModeFeedback.stepIn,
    onHandBack: ZoneModeFeedback.handBack,
  );
  FitnessBikeZoneTrainer? _zoneTrainerCache;
  ZoneTrainer? _zoneTrainer() {
    final definition = connection.proxyDevices.map((p) => p.fitnessBike).nonNulls.firstOrNull;
    if (definition == null) return _zoneTrainerCache = null;
    final cached = _zoneTrainerCache;
    if (cached != null && identical(cached.definition, definition)) return cached;
    return _zoneTrainerCache = FitnessBikeZoneTrainer(definition);
  }

  final connection = Connection();

  /// Which trainer app connected in this session, next to [Connection]'s own
  /// record of the devices that did. Kept current by [Connection.initialize].
  late final appConnectionLatch = AppConnectionLatch(
    pickedApp: () => settings.getTrainerApp()?.name,
    connectedOverRealMethod: () => logic.connectedNonLocalTrainerConnections.isNotEmpty,
  );
  late final workoutRecorder = WorkoutRecorder();
  ScreenRecordingService screenRecording = ScreenRecordingService(backend: createScreenRecorderBackend());

  late final supabase = Supabase.instance.client;
  late final whooshLink = WhooshLink();
  BridgeUsageTracker? _bridgeUsageTracker;
  BridgeUsageTracker get bridgeUsageTracker {
    _bridgeUsageTracker ??= BridgeUsageTracker(
      prefs: settings.prefs,
      dailyLimit: IAPManager.vsDailyTrialLimit,
    );
    return _bridgeUsageTracker!;
  }

  late final zwiftEmulator = ZwiftEmulator();
  late final zwiftMdnsEmulator = FtmsMdnsEmulator();
  late final rouvyMdnsEmulator = RouvyMdnsEmulator();
  late final obpMdnsEmulator = OpenBikeControlMdnsEmulator();
  late final local = Local();
  late final obpBluetoothEmulator = OpenBikeControlBluetoothEmulator();
  late final obpBrowserEmulator = OpenBikeControlBrowserEmulator();
  late final bc2BluetoothEmulator = CycplusBc2BluetoothEmulator();

  /// MyWhoosh's on-screen buttons (junctions, ERG, menus) on this device.
  ScreenActions screenActions = ScreenActions(const MethodChannelScreenDriver(app: 'MyWhoosh'));

  /// Switches between the trainer app and another app on this computer.
  AppSwitcher appSwitcher = AppSwitcher();

  /// Streams steering devices' calibrated angle to connected OpenBikeControl
  /// apps as `0x1B`. Not final: tests swap in their own.
  late ObcSteeringAngleBroadcaster obcSteeringAngle = ObcSteeringAngleBroadcaster(
    sinks: () => logic.connectedTrainerConnections.whereType<SteeringAngleSink>(),
    isAllowed: obcSteeringAngleAllowed,
  );

  /// Sends how far the paddles assigned to Look Around are pulled to connected
  /// OpenBikeControl apps as `0x1C`. Not final: tests swap in their own.
  late ObcLookAroundBroadcaster obcLookAround = ObcLookAroundBroadcaster(
    sinks: () => logic.connectedTrainerConnections.whereType<LookAroundSink>(),
  );

  /// Sends how far the paddles assigned to Brake are pulled to connected
  /// OpenBikeControl apps as the strength of `0x1A`. Not final: tests swap in
  /// their own.
  late ObcBrakeBroadcaster obcBrake = ObcBrakeBroadcaster(
    sinks: () => logic.connectedTrainerConnections.whereType<BrakeSink>(),
  );

  /// The bridged trainer's virtual gear, as connected OpenBikeControl apps get it.
  late final obcBridgeGear = BridgeGearPosition(proxies: () => connection.proxyDevices);

  /// Reports [obcBridgeGear] to connected OpenBikeControl apps as `0x03` Gear Set.
  late final obcGear = ObcGearBroadcaster(
    sinks: () => logic.connectedTrainerConnections.whereType<GearStateSink>(),
    position: obcBridgeGear,
  );

  /// Keeps TrainingPeaks Virtual's gear readout in step with [obcBridgeGear].
  late final obcShiftMirror = ObcShiftMirror(
    sinks: () => logic.connectedTrainerConnections.whereType<GearStateSink>(),
    position: obcBridgeGear,
    neutralGear: () => obcBridgeGear.neutralGear,
    pedalling: obcBridgeGear.pedalling,
    paused: obcBridgeGear.appShiftsPaused,
    load: () => settings.getTpvGear(),
    save: (gear) => unawaited(settings.setTpvGear(gear)),
    mirrorsTo: (app) => app.appId == 'trainingpeaks-virtual',
  );
  late final remotePairing = RemotePairing();
  late final remoteKeyboardPairing = RemoteKeyboardPairing();
  late final emulation = EmulationManager();
  late final sensors = SensorHub();

  /// Warns once when a power meter, strap or cadence sensor runs low.
  /// Reassignable so tests can record instead of notifying.
  late SensorBatteryAlerts sensorBatteryAlerts = SensorBatteryAlerts(notify: showSensorBatteryLow);

  /// Debug-only fake power/cadence/heart rate, started from the debug menu.
  late final pedallingSimulation = PedallingSimulation(sensors);

  /// Debug-only trainer app stand-in: rides a hilly route by sending FTMS
  /// grades to the bridged trainer (and so to an incline device), started
  /// from the debug menu.
  late final trainerSimulation = TrainerSimulation(
    write: (bytes) {
      final fbd = ftmsEmulator.fitnessBike;
      if (fbd == null) return false;
      fbd.onWriteRequest(FitnessBikeDefinition.FITNESS_MACHINE_CONTROL_POINT_UUID, bytes);
      return true;
    },
    trainerAppConnected: () => logic.connectedNonLocalTrainerConnections.isNotEmpty,
  );

  /// The rider's own slope and wind for riding in SIM without a trainer app
  /// (Ride → the terrain sheet). Paused while the debug route rides.
  late final manualTerrain = ManualTerrain(
    prefs: () => settings.isInitialized ? settings.prefs : null,
    definition: () => connection.proxyDevices.map((p) => p.fitnessBike).nonNulls.firstOrNull,
    // An app on the bridge's virtual trainer, or any other app connection:
    // the terrain never competes with an app.
    trainerAppConnected: () =>
        connection.proxyDevices.any((p) => p.isConnectedListenable.value) ||
        logic.connectedNonLocalTrainerConnections.isNotEmpty ||
        trainerSimulation.isRunning.value,
    bikeControlIsTarget: () => settings.getTrainerApp() is BikeControl,
  );

  late final mediaKeyHandler = MediaKeyHandler();

  /// Phone-side shift feedback (haptics / sound). Not final: tests swap in a
  /// recording fake to assert the call sites without a platform.
  late ShiftFeedbackService shiftFeedback = ShiftFeedbackService(
    settings: settings,
    haptics: const PlatformShiftHaptics(),
    controllerHaptics: const GamepadShiftHaptics(),
    createSoundPlayer: createShiftSoundPlayer,
    onError: (context, e, s) => recordError(e, s, context: context),
  );

  /// Haptic feedback commands from OpenBikeControl apps, played on this phone
  /// and on connected controllers that can vibrate.
  late ObcHapticsService obcHaptics = ObcHapticsService(
    phone: () => PhoneHapticTarget.forPlatform,
    controllers: () => connection.controllerDevices.whereType<HapticTarget>(),
    controllerVibrationEnabled: () => settings.isInitialized && settings.getVibrationEnabled(),
    onError: (context, e, s) => recordError(e, s, context: context),
  );

  /// Apple Health on iPhone/iPad, Health Connect on Android, none elsewhere.
  late final HealthWorkoutChannel? _healthWorkoutChannel = kIsWeb
      ? null
      : Platform.isIOS
      ? MethodChannelHealthWorkout.appleHealth()
      : Platform.isAndroid
      ? MethodChannelHealthWorkout.healthConnect()
      : null;

  /// Every ride: recorded automatically from the first pedal stroke (or by
  /// hand), saved as .fit with its summary, sent to Health once the rider
  /// said yes. Not final: tests swap in a fresh instance (fake channel,
  /// in-memory repository and prefs).
  late RideService rides = RideService(
    recorder: workoutRecorder,
    prefs: RidePreferences(settings.prefs),
    repository: WorkoutRepository(onError: (e, s, context) => recordError(e, s, context: context)),
    source: rideSource,
    health: _healthWorkoutChannel,
    feedback: RideToastFeedback(
      notifications: flutterLocalNotificationsPlugin,
      openHealthSettings: () => rides.openHealthSettings(),
    ),
    trainerName: () => rideSource()?.sourceName,
    appName: () => switch (settings.getTrainerApp()?.name) {
      final name? => shownTrainerAppName(name),
      null => null,
    },
    trainerApp: () => settings.getTrainerApp(),
    target: () => settings.getLastTarget(),
    isForeground: () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    onError: (e, s, context) => recordError(e, s, context: context),
    log: (message) => connection.signalNotification(LogNotification('Rides: $message')),
  );

  /// Strava / intervals.icu: the connected accounts and the uploads to them.
  late ActivitySyncService activitySync = ActivitySyncService(
    api: ActivitySyncApi(
      baseUrl: 'https://pikrcyynovdvogrldfnw.supabase.co/functions/v1/activity-sync',
      anonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
      accessToken: () async {
        try {
          return await freshAccessToken(supabase.auth);
        } on AuthRetryableFetchException catch (e) {
          // The refresh never reached the server: offline, not signed out.
          throw ActivitySyncException('network', message: e.toString());
        }
      },
    ),
    prefs: settings.prefs,
    isSignedIn: () {
      // Signed out when Supabase never initialised (tests, a build without it).
      try {
        return hasAccount(supabase.auth.currentUser);
      } catch (_) {
        return false;
      }
    },
    openUrl: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
    platform: switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      _ => 'linux',
    },
    readBytes: (ride) async => Uint8List.fromList(await rides.repository.readBytes(ride)),
    recordUpload: (ride, service, record) => rides.recordUpload(ride, service.id, record),
    onError: (e, s, context) => recordError(e, s, context: context),
  );

  /// What a ride records from: the first connected trainer BikeControl
  /// bridges, else an external power or cadence sensor. A heart-rate strap
  /// alone is not a ride. A second power meter picked for comparison rides
  /// along beside the main power.
  TrainerMetrics? rideSource() => _rideSource()?.withCompare(
    value: sensors.compareValue,
    name: sensors.compareName,
    mainName: sensors.mainName,
  );

  /// The first connected trainer BikeControl bridges, as [_rideSource] picks
  /// it: its name and its own reading per quantity, before a picked sensor
  /// replaces it. What the hub compares a main sensor with.
  ({String name, int? Function(SensorQuantity quantity) reading})? bridgedTrainer() {
    for (final device in connection.proxyDevices) {
      if (!device.isConnected) continue;
      final active = device.emulator.activeDefinition;
      final definition = TrainerMetrics.fromDefinition(active) != null
          ? active
          : TrainerMetrics.fromDefinition(device.fitnessBike) != null
          ? device.fitnessBike
          : null;
      if (definition == null) continue;
      return (name: device.toString(), reading: (q) => TrainerMetrics.ownReading(definition, q));
    }
    return null;
  }

  TrainerMetrics? _rideSource() {
    for (final device in connection.proxyDevices) {
      if (!device.isConnected) continue;
      final metrics =
          TrainerMetrics.fromDefinition(device.emulator.activeDefinition) ??
          TrainerMetrics.fromDefinition(device.fitnessBike);
      if (metrics != null) return metrics.named(device.toString());
    }
    return metricsFromSensors(
      sensors.sources,
      selected: (quantity) => sensors.selectionFor(quantity),
    );
  }

  late final logic = CoreLogic();
  late final permissions = Permissions();

  /// The server's on/off switch for the help assistant; entry points hide
  /// while it is off. Started from main.
  late final helpAssistantAvailability = HelpAssistantAvailability();

  /// The screen on top, for the help assistant opened from it.
  late final assistantScreens = AssistantScreenRegistry();

  late final helpAssistantOutcomes = HelpAssistantOutcomeTracker(
    prefs: settings.prefs,
    send: (id, rodeAt) => HelpAssistantService(onAnswered: (_) {}).reportOutcome(id, rodeAt),
  );

  FeedbackPromptService? _feedbackPromptService;
  FeedbackPromptService get feedbackPromptService {
    return _feedbackPromptService ??= FeedbackPromptService(
      settings: settings,
      trainerConnections: logic.trainerConnections.map((t) => t.isConnected).toList(),
      // Owners only: Base bought outright (`isPurchased`, which the Linux
      // build sets because Base is free there) or a paid Pro entitlement
      // (Pro forever as well as the subscriptions, but not a store's free
      // Pro trial — see `IAPManager.ownsPaidTier`). Free riders — mid-trial
      // or long past it — are never asked for feedback or a rating.
      ownsPaidTier: () => IAPManager.instance.ownsPaidTier,
    );
  }

  /// Stops all active BLE connection methods and disables their settings.
  /// Call this before enabling a new BLE connection to ensure mutual exclusivity.
  Future<void> stopAllBleConnections() async {
    if (settings.getZwiftBleEmulatorEnabled()) {
      settings.setZwiftBleEmulatorEnabled(false);
      await zwiftEmulator.stopAdvertising();
    }
    if (settings.getObpBleEnabled()) {
      settings.setObpBleEnabled(false);
      await obpBluetoothEmulator.stopServer();
    }
    if (settings.getBc2BleEnabled()) {
      settings.setBc2BleEnabled(false);
      await bc2BluetoothEmulator.stopServer();
    }
    if (settings.getRemoteControlEnabled()) {
      settings.setRemoteControlEnabled(false);
      await remotePairing.stopAdvertising();
    }
    if (settings.getRemoteKeyboardControlEnabled()) {
      settings.setRemoteKeyboardControlEnabled(false);
      await remoteKeyboardPairing.stopAdvertising();
    }
  }
}

class Permissions {
  /// The part of [getScanRequirements] a scan can't run without. Notifications
  /// (and, in onboarding, Bluetooth advertising for a Bluetooth-only app) are
  /// asked for in the same breath, but a rider who declines them must
  /// still find their controller — every scan gate reads this, not the full
  /// list. Informational rows (a PC without a Bluetooth adapter) don't block
  /// either: Wi-Fi trainers and gamepads are found without Bluetooth.
  static List<PlatformRequirement> blockingScan(List<PlatformRequirement> missing) => missing
      .where((r) => r is! NotificationRequirement && r is! BluetoothAdvertiseRequirement && !r.isInformational)
      .toList();

  /// Permissions to ask for before *scanning for Bluetooth devices*.
  ///
  /// Callers gate the scan on [blockingScan] of this list, so everything else
  /// here must stay Bluetooth-only. Local Network deliberately isn't here: a denial would
  /// silently kill BLE scanning, and probing it pops the system dialog at app
  /// start, before onboarding has been shown. It's gated per connection method
  /// instead — see [localNetworkRequirements].
  Future<List<PlatformRequirement>> getScanRequirements() async {
    final List<PlatformRequirement> list;
    if (screenshotMode || demoHidePermissions) {
      list = [];
    } else if (kIsWeb) {
      final availability = await UniversalBle.getBluetoothAvailabilityState();
      if (availability == AvailabilityState.unsupported) {
        list = [UnsupportedPlatform()];
      } else {
        list = [BluetoothTurnedOn()];
      }
    } else if (Platform.isMacOS) {
      list = [
        BluetoothTurnedOn(),
        NotificationRequirement(),
      ];
    } else if (Platform.isIOS) {
      list = [
        BluetoothTurnedOn(),
        NotificationRequirement(),
      ];
    } else if (Platform.isWindows) {
      list = [
        BluetoothTurnedOn(),
        NotificationRequirement(),
      ];
    } else if (Platform.isLinux) {
      list = [
        BluetoothTurnedOn(),
      ];
    } else if (Platform.isAndroid) {
      final deviceInfoPlugin = DeviceInfoPlugin();
      final deviceInfo = await deviceInfoPlugin.androidInfo;
      list = [
        if (deviceInfo.version.sdkInt <= 30)
          LocationRequirement()
        else ...[
          BluetoothScanRequirement(),
          BluetoothConnectRequirement(),
        ],
        BluetoothTurnedOn(),
        NotificationRequirement(),
      ];
    } else {
      list = [UnsupportedPlatform()];
    }

    await Future.wait(list.map((e) => e.getStatus()));
    return list.where((e) => !e.status).toList();
  }

  List<PlatformRequirement> getLocalControlRequirements() {
    // Touch control: the full accessibility disclosure, not the keys-only one.
    return [HostPlatform.isAndroid ? AccessibilityRequirement(forGestures: true) : KeyboardRequirement()];
  }

  List<PlatformRequirement> getRemoteControlRequirements() {
    return [
      BluetoothTurnedOn(),
      if (Platform.isAndroid) ...[
        BluetoothScanRequirement(),
        BluetoothConnectRequirement(),
        BluetoothAdvertiseRequirement(),
      ],
    ];
  }
}

extension Granted on List<PlatformRequirement> {
  Future<bool> get allGranted async {
    await Future.wait(map((e) => e.getStatus()));
    return where((element) => !element.status).isEmpty;
  }
}

class CoreLogic {
  bool get showLocalControl {
    return core.settings.getLastTarget()?.connectionType == ConnectionType.local &&
        core.settings.getTrainerApp()?.acceptsSimulatedInput != false &&
        (HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isLinux || HostPlatform.isAndroid);
  }

  /// Whether MyWhoosh's on-screen buttons can be pressed from here at all: it
  /// runs on this device, and the system lets BikeControl look at its window.
  bool get showScreenActions =>
      showLocalControl &&
      core.screenActions.supported &&
      core.settings.getTrainerApp() is MyWhoosh &&
      (HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isAndroid);

  /// Whether a button can switch to another app: the trainer app runs on this
  /// computer. Android has its own system buttons for it.
  bool get showAppSwitch => showLocalControl && (HostPlatform.isMacOS || HostPlatform.isWindows);

  /// Whether MyWhoosh's emotes are picked on its screen: Android has no keys
  /// for them.
  bool get showEmotesOnScreen => showScreenActions && HostPlatform.isAndroid;

  /// Whether a button with [action] presses something on MyWhoosh's screen.
  bool isPressedOnScreen(InGameAction? action) =>
      screenActionsEnabled &&
      core.screenActions.handles(action) &&
      (action != InGameAction.emote || showEmotesOnScreen);

  /// On with the Local connection. Android needs the rider's consent first.
  bool get screenActionsEnabled =>
      showScreenActions &&
      core.settings.getLocalEnabled() &&
      (!HostPlatform.isAndroid || core.settings.getScreenActionsConsent());

  /// Whether MyWhoosh takes fewer actions than it could: it runs on another
  /// device, or its on-screen buttons can't be pressed from here.
  bool get lacksScreenActions => core.settings.getTrainerApp() is MyWhoosh && !showScreenActions;

  /// Whether only Local carries the buttons. It never hears back from the
  /// trainer app, so nothing may call the app connected then.
  bool get onlyLocalConnected {
    final connected = connectedTrainerConnections;
    return connected.isNotEmpty && connected.every((c) => identical(c, core.local));
  }

  bool get canRunAndroidService {
    return HostPlatform.isAndroid && core.actionHandler is AndroidActions;
  }

  Future<bool> isAndroidServiceRunning() async {
    if (canRunAndroidService) {
      return (core.actionHandler as AndroidActions).accessibilityHandler.isRunning();
    }
    return false;
  }

  bool get isZwiftBleEnabled {
    return core.settings.getZwiftBleEmulatorEnabled() && showZwiftBleEmulator;
  }

  bool get isZwiftMdnsEnabled {
    return core.settings.getZwiftMdnsEmulatorEnabled() && showZwiftMsdnEmulator;
  }

  bool get isObpBleEnabled {
    return core.settings.getObpBleEnabled() && showObpBluetoothEmulator;
  }

  bool get isObpBrowserEnabled {
    return core.settings.getObpBrowserEnabled() && showObpBrowserExtension;
  }

  bool get isBc2BleEnabled {
    return core.settings.getBc2BleEnabled() && showBc2BluetoothEmulator;
  }

  bool get isObpMdnsEnabled {
    return core.settings.getObpMdnsEnabled() && showObpMdnsEmulator;
  }

  bool get isMyWhooshLinkEnabled {
    return core.settings.getMyWhooshLinkEnabled() && showMyWhooshLink;
  }

  bool get showZwiftBleEmulator {
    final app = core.settings.getTrainerApp();
    return app != null &&
        app.supports(AppConnectionMethod.zwiftBle) &&
        core.settings.getLastTarget() != Target.thisDevice;
  }

  bool get showZwiftMsdnEmulator {
    final app = core.settings.getTrainerApp();
    return app != null && (app.supports(AppConnectionMethod.zwiftMdns) || app.supports(AppConnectionMethod.rouvyMdns));
  }

  bool get showObpMdnsEmulator {
    final app = core.settings.getTrainerApp();
    return app != null && (app.supports(AppConnectionMethod.obpMdns) || app.supports(AppConnectionMethod.obpDirCon));
  }

  bool get showObpBluetoothEmulator {
    final app = core.settings.getTrainerApp();
    return app != null &&
        app.supports(AppConnectionMethod.obpBle) &&
        core.settings.getLastTarget() != Target.thisDevice;
  }

  /// A browser trainer app (Grimpa) on this computer can't see this
  /// computer's own Bluetooth peripheral; the BikeControl browser extension
  /// carries OpenBikeControl to it over loopback instead.
  bool get showObpBrowserExtension {
    final app = core.settings.getTrainerApp();
    return app != null && browserExtensionReaches(app);
  }

  /// BC2 is a Bluetooth peripheral the trainer app pairs with, so the app
  /// has to run on another device.
  bool get showBc2BluetoothEmulator {
    final app = core.settings.getTrainerApp();
    return app != null &&
        app.supports(AppConnectionMethod.cycplusBc2Ble) &&
        core.settings.getLastTarget() != Target.thisDevice;
  }

  bool get isRemoteControlEnabled {
    return core.settings.getRemoteControlEnabled() && showRemote;
  }

  bool get isRemoteKeyboardControlEnabled {
    return core.settings.getRemoteKeyboardControlEnabled() && showRemote;
  }

  bool get showMyWhooshLink =>
      core.settings.getTrainerApp() is MyWhoosh &&
      core.settings.getLastTarget() != null &&
      core.whooshLink.isCompatible(core.settings.getLastTarget()!);

  /// Remote control pairs BikeControl as a Bluetooth keyboard/mouse to the other
  /// device, so it is only worth offering for apps that read that input at all.
  bool get showRemote =>
      core.settings.getLastTarget() != Target.thisDevice &&
      core.settings.getTrainerApp()?.acceptsSimulatedInput != false &&
      core.actionHandler is RemoteActions;

  bool get showForegroundMessage =>
      core.actionHandler is RemoteActions && !kIsWeb && Platform.isIOS && core.remotePairing.isConnected.value;

  AppInfo? get obpConnectedApp =>
      core.obpMdnsEmulator.connectedApp.value ??
      core.obpBluetoothEmulator.connectedApp.value ??
      core.obpBrowserEmulator.connectedApp.value;

  /// Supported OBP buttons for the currently-selected trainer app.
  /// Order: last-persisted list (overwritten on every AppInfo) → trainer-app
  /// hard-coded defaults → empty when no trainer is selected.
  List<ControllerButton> get obpSupportedButtons {
    final trainerApp = core.settings.getTrainerApp();
    if (trainerApp == null) return const [];
    final stored = core.settings.getObpSupportedButtons(trainerApp.name);
    if (stored != null && stored.isNotEmpty) return stored;
    return trainerApp.defaultObpSupportedButtons;
  }

  List<InGameAction> get obpSupportedActions => obpSupportedButtons.mapNotNull((b) => b.action).toList();

  bool get emulatorEnabled =>
      screenshotMode ||
      (core.settings.getMyWhooshLinkEnabled() && showMyWhooshLink) ||
      (core.settings.getZwiftBleEmulatorEnabled() && showZwiftBleEmulator) ||
      (core.settings.getZwiftMdnsEmulatorEnabled() && showZwiftMsdnEmulator) ||
      (core.settings.getObpBleEnabled() && showObpBluetoothEmulator) ||
      isObpBrowserEnabled ||
      isBc2BleEnabled ||
      (core.settings.getObpMdnsEnabled() && showObpMdnsEmulator);

  bool get showObpActions =>
      (core.settings.getObpBleEnabled() && showObpBluetoothEmulator) ||
      isObpBrowserEnabled ||
      (core.settings.getObpMdnsEnabled() && showObpMdnsEmulator);

  bool get ignoreWarnings => core.settings.getTrainerApp()?.connections.isNotEmpty == true;

  bool get showLocalRemoteOptions =>
      core.actionHandler.supportedModes.isNotEmpty &&
      (showLocalControl || isRemoteControlEnabled || isRemoteKeyboardControlEnabled);

  /// The "Simulate keyboard shortcut" card is shown when the keyboard mode is
  /// supported and either Local is available (may be disabled — tapping then
  /// prompts to enable it) or remote-keyboard control is already enabled.
  bool get showLocalKeyboardCard =>
      core.actionHandler.supportedModes.contains(SupportedMode.keyboard) &&
      (showLocalControl || isRemoteKeyboardControlEnabled);

  /// The "Simulate touch / mouse" card is shown when the touch mode is
  /// supported and either Local is available or remote control is enabled.
  bool get showLocalTouchCard =>
      core.actionHandler.supportedModes.contains(SupportedMode.touch) && (showLocalControl || isRemoteControlEnabled);

  /// Whether any method that rides on the LAN is switched on.
  ///
  /// Answers both "is Apple's Local Network permission this rider's problem"
  /// and "is the network troubleshooter worth offering" — the two have the
  /// same precondition.
  bool get hasNetworkMethodEnabled => isZwiftMdnsEnabled || isObpMdnsEnabled || isMyWhooshLinkEnabled;

  /// Whether a permission check triggered by app launch should be skipped.
  ///
  /// Reuses navigation's own onboarding decision so the two cannot drift.
  /// Safe to read during `Connection.initialize()`: `setLastSeenVersion` is
  /// written later (navigation.dart), so the pref still holds the previous
  /// launch's value here.
  bool get deferLaunchPermissions => deferLaunchPermissionChecks(
    onboardingAction: decideOnboardingTrigger(
      lastSeenVersion: core.settings.getLastSeenVersion(),
      onboardingState: core.settings.getOnboardingState(),
    ),
  );

  bool get hasNoConnectionMethod =>
      !screenshotMode &&
      // Apps that take no controller input have no method to pick, so the
      // absence of one is the finished state rather than an unfinished setup.
      (core.settings.getTrainerApp()?.receivesButtonEvents ?? true) &&
      !isZwiftBleEnabled &&
      !isZwiftMdnsEnabled &&
      !isBc2BleEnabled &&
      !showObpActions &&
      !(core.settings.getMyWhooshLinkEnabled() && showMyWhooshLink) &&
      !showLocalRemoteOptions;

  bool get hasRecommendedConnectionMethods =>
      showObpBluetoothEmulator ||
      showObpBrowserExtension ||
      showBc2BluetoothEmulator ||
      showObpMdnsEmulator ||
      showLocalControl ||
      showZwiftBleEmulator ||
      showZwiftMsdnEmulator ||
      showMyWhooshLink;

  bool get hasOfficialConnectionMethods =>
      showObpBluetoothEmulator ||
      showObpBrowserExtension ||
      showBc2BluetoothEmulator ||
      showObpMdnsEmulator ||
      showZwiftBleEmulator ||
      showZwiftMsdnEmulator;

  List<TrainerConnection> get connectedTrainerConnections => <TrainerConnection>[
    if (isObpMdnsEnabled) core.obpMdnsEmulator,
    if (isObpBleEnabled) core.obpBluetoothEmulator,
    if (isObpBrowserEnabled) core.obpBrowserEmulator,
    if (isBc2BleEnabled) core.bc2BluetoothEmulator,
    if (core.settings.getLocalEnabled()) core.local,
    if (isMyWhooshLinkEnabled) core.whooshLink,
    if (isZwiftBleEnabled) core.zwiftEmulator,
    if (isZwiftMdnsEnabled) core.settings.getTrainerApp() is Rouvy ? core.rouvyMdnsEmulator : core.zwiftMdnsEmulator,
    if (isRemoteControlEnabled) core.remotePairing,
    if (isRemoteKeyboardControlEnabled) core.remoteKeyboardPairing,
  ].filter((e) => e.isConnected.value).toList();

  List<TrainerConnection> get connectedNonLocalTrainerConnections => <TrainerConnection>[
    if (isObpMdnsEnabled) core.obpMdnsEmulator,
    if (isObpBleEnabled) core.obpBluetoothEmulator,
    if (isObpBrowserEnabled) core.obpBrowserEmulator,
    if (isBc2BleEnabled) core.bc2BluetoothEmulator,
    if (isMyWhooshLinkEnabled) core.whooshLink,
    if (isZwiftBleEnabled) core.zwiftEmulator,
    if (isZwiftMdnsEnabled) core.settings.getTrainerApp() is Rouvy ? core.rouvyMdnsEmulator : core.zwiftMdnsEmulator,
    if (isRemoteControlEnabled) core.remotePairing,
    if (isRemoteKeyboardControlEnabled) core.remoteKeyboardPairing,
  ].filter((e) => e.isConnected.value).toList();

  List<TrainerConnection> get enabledTrainerConnections => <TrainerConnection>[
    if (isObpBleEnabled) core.obpBluetoothEmulator,
    if (isObpBrowserEnabled) core.obpBrowserEmulator,
    if (isBc2BleEnabled) core.bc2BluetoothEmulator,
    if (isObpMdnsEnabled) core.obpMdnsEmulator,
    if (core.settings.getLocalEnabled() && showLocalControl) core.local,
    if (isMyWhooshLinkEnabled) core.whooshLink,
    if (isZwiftBleEnabled) core.zwiftEmulator,
    if (isZwiftMdnsEnabled) core.settings.getTrainerApp() is Rouvy ? core.rouvyMdnsEmulator : core.zwiftMdnsEmulator,
    if (isRemoteControlEnabled) core.remotePairing,
    if (isRemoteKeyboardControlEnabled) core.remoteKeyboardPairing,
  ].sortedBy((e) => e.isConnected.value ? 0 : 1);

  /// Resolves the Bridge (Virtual Shifting) transport — Bluetooth or WiFi —
  /// from the user's currently enabled Trainer Connections. Bluetooth wins
  /// over WiFi when both are enabled because it survives backgrounding on
  /// iOS and avoids LAN reachability issues; the Connection Settings card
  /// is the user's authoritative input. Returns `null` when no enabled
  /// connection carries trainer telemetry (e.g. only `local` is on).
  TrainerConnectionType? preferredBridgeTransport(List<TrainerConnection> enabled) {
    for (final conn in enabled) {
      if (conn.virtualShiftingTransport == TrainerConnectionType.bluetooth) {
        return TrainerConnectionType.bluetooth;
      }
    }
    for (final conn in enabled) {
      if (conn.virtualShiftingTransport == TrainerConnectionType.wifi) {
        return TrainerConnectionType.wifi;
      }
    }
    return null;
  }

  /// The connections that count as "the trainer app is receiving commands".
  ///
  /// Local control is a fallback, not an answer: it types into whatever window
  /// happens to be in front, so it reports connected the moment it is switched
  /// on and says nothing about whether the trainer app is reachable. With a
  /// network method also enabled — the default for MyWhoosh — counting Local
  /// would call the app connected while the method the rider actually rides on
  /// sat unactivated.
  ///
  /// When Local is all there is, it IS the answer and counts. Same distinction
  /// [InactivityDisconnector] draws between `isTrainerAppConnected` and
  /// `isOnlyLocalActive`.
  List<TrainerConnection> get appFacingConnections {
    final onlyLocal = enabledNonLocalTrainerConnections.isEmpty && core.settings.getLocalEnabled();
    return onlyLocal ? connectedTrainerConnections : connectedNonLocalTrainerConnections;
  }

  List<TrainerConnection> get enabledNonLocalTrainerConnections => <TrainerConnection>[
    if (isObpBleEnabled) core.obpBluetoothEmulator,
    if (isObpBrowserEnabled) core.obpBrowserEmulator,
    if (isBc2BleEnabled) core.bc2BluetoothEmulator,
    if (isObpMdnsEnabled) core.obpMdnsEmulator,
    if (isMyWhooshLinkEnabled) core.whooshLink,
    if (isZwiftBleEnabled) core.zwiftEmulator,
    if (isZwiftMdnsEnabled) core.settings.getTrainerApp() is Rouvy ? core.rouvyMdnsEmulator : core.zwiftMdnsEmulator,
    if (isRemoteControlEnabled) core.remotePairing,
    if (isRemoteKeyboardControlEnabled) core.remoteKeyboardPairing,
  ];

  List<TrainerConnection> get trainerConnections => <TrainerConnection>[
    if (showObpMdnsEmulator) core.obpMdnsEmulator,
    if (showObpBluetoothEmulator) core.obpBluetoothEmulator,
    if (showObpBrowserExtension) core.obpBrowserEmulator,
    if (showBc2BluetoothEmulator) core.bc2BluetoothEmulator,
    if (showMyWhooshLink) core.whooshLink,
    if (showZwiftBleEmulator) core.zwiftEmulator,
    if (showZwiftMsdnEmulator) core.settings.getTrainerApp() is Rouvy ? core.rouvyMdnsEmulator : core.zwiftMdnsEmulator,
    if (showRemote) core.remotePairing,
    if (showRemote) core.remoteKeyboardPairing,
  ];

  Future<bool> isTrainerConnected() async {
    if (screenshotMode) {
      return true;
    } else if (connectedNonLocalTrainerConnections.isNotEmpty) {
      // A live network/BLE link reaches the trainer app whatever Local's state
      // is — on Android a stopped accessibility service must not veto it.
      return true;
    } else if (showLocalControl && core.settings.getLocalEnabled()) {
      if (canRunAndroidService) {
        return isAndroidServiceRunning();
      } else {
        return true;
      }
    } else if (connectedTrainerConnections.isNotEmpty) {
      return true;
    } else {
      return false;
    }
  }

  /// Polls for a usable network address while a network method is waiting to
  /// start; null otherwise.
  Timer? _networkWaitTimer;

  /// Whether a network method's start failure is just "no network yet". When it
  /// is, the methods are started again once an address appears and the caller
  /// must leave the method enabled.
  ///
  /// BikeControl often launches before Wi-Fi is up (autostart at login). The
  /// start then fails with no usable address, and the failure handler used to
  /// switch the method off for good, so MyWhoosh's BikeControl button stayed
  /// dead until the rider found and re-enabled it.
  @visibleForTesting
  Future<bool> waitForNetworkIfOffline() async {
    if (await AdvertisedAddressPicker.pick() != null) return false;
    _networkWaitTimer ??= Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (await AdvertisedAddressPicker.pick() == null || !timer.isActive) return;
      timer.cancel();
      _networkWaitTimer = null;
      startEnabledConnectionMethod();
    });
    return true;
  }

  /// [userInitiated] opts out of the onboarding deferral below. Use it when the
  /// rider just did something that should visibly take effect — granting a
  /// permission, finishing the wizard — as opposed to the unsolicited call at
  /// app launch.
  void startEnabledConnectionMethod({bool userInitiated = false}) async {
    if (screenshotMode) {
      return;
    }
    // The wizard owns the screen and drives its own methods (see
    // setOnboardingMethodEnabled, which starts servers directly), so nothing is
    // lost by holding off — and a permission prompt or warning toast arriving
    // from behind it explains nothing.
    if (!userInitiated && deferLaunchPermissions) {
      return;
    }
    if (isZwiftBleEnabled &&
        await core.permissions.getRemoteControlRequirements().allGranted &&
        !core.zwiftEmulator.isStarted.value) {
      core.zwiftEmulator.startAdvertising(() {}).catchError((e, s) {
        recordError(e, s, context: 'Zwift BLE Emulator');
        core.settings.setZwiftBleEmulatorEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start Zwift mDNS Emulator: $e'),
        );
      });
    }
    // The BLE branches below already gate on their permissions; the network
    // ones used to start unconditionally and fail silently when Local Network
    // was off. Only probe when a network method is actually enabled — probing
    // is what raises the system prompt, and a rider running BLE only should
    // never see it.
    // No toast on failure: the app card carries this as a required step now,
    // which stays put instead of scrolling away.
    final localNetworkOk = !hasNetworkMethodEnabled || await localNetworkRequirements().allGranted;

    if (isZwiftMdnsEnabled && localNetworkOk) {
      if (core.settings.getTrainerApp() is Rouvy) {
        // Never the Zwift one: it puts the Zwift controller on the trainer
        // bridge, where Rouvy must not see it.
        if (!core.rouvyMdnsEmulator.isStarted.value) {
          core.rouvyMdnsEmulator.startServer().catchError((e, s) async {
            if (await waitForNetworkIfOffline()) return;
            recordError(e, s, context: 'Rouvy mDNS Emulator');
            core.settings.setZwiftMdnsEmulatorEnabled(false);
            core.connection.signalNotification(
              AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start Rouvy mDNS Emulator: $e'),
            );
          });
        }
      } else if (!core.zwiftMdnsEmulator.isStarted.value) {
        core.zwiftMdnsEmulator.startServer().catchError((e, s) async {
          if (await waitForNetworkIfOffline()) return;
          recordError(e, s, context: 'Zwift mDNS Emulator');
          core.settings.setZwiftMdnsEmulatorEnabled(false);
          core.connection.signalNotification(
            AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start Zwift mDNS Emulator: $e'),
          );
        });
      }
    }

    if (isObpMdnsEnabled && isMyWhooshLinkEnabled) {
      // this doesn't make much sense to have both running at the same time, so disable Whoosh Link if OBP mDNS is enabled
      core.settings.setMyWhooshLinkEnabled(false);
    }

    if (isObpMdnsEnabled && localNetworkOk && !core.obpMdnsEmulator.isStarted.value) {
      core.obpMdnsEmulator.startServer().catchError((e, s) async {
        if (await waitForNetworkIfOffline()) return;
        recordError(e, s, context: 'OBP mDNS Emulator');
        core.settings.setObpMdnsEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start OpenBikeControl mDNS Emulator: $e'),
        );
      });
    }
    if (isObpBleEnabled &&
        await core.permissions.getRemoteControlRequirements().allGranted &&
        !core.obpBluetoothEmulator.isStarted.value) {
      core.obpBluetoothEmulator.startServer().catchError((e, s) {
        recordError(e, s, context: 'OBP BLE Emulator');
        core.settings.setObpBleEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start OpenBikeControl BLE Emulator: $e'),
        );
      });
    }

    if (isObpBrowserEnabled && !core.obpBrowserEmulator.isStarted.value) {
      core.obpBrowserEmulator.startServer().catchError((e, s) {
        recordError(e, s, context: 'OBP browser emulator');
        core.connection.signalNotification(
          AlertNotification(
            LogLevel.LOGLEVEL_WARNING,
            OpenBikeControlBrowserEmulator.startErrorMessage(AppLocalizations.current, e),
          ),
        );
      });
    }

    if (isBc2BleEnabled &&
        await core.permissions.getRemoteControlRequirements().allGranted &&
        !core.bc2BluetoothEmulator.isStarted.value) {
      core.bc2BluetoothEmulator.startServer().catchError((e, s) {
        recordError(e, s, context: 'BC2 BLE Emulator');
        core.settings.setBc2BleEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start BC2 BLE Emulator: $e'),
        );
      });
    }

    if (isMyWhooshLinkEnabled && localNetworkOk && !core.whooshLink.isStarted.value) {
      core.connection.startMyWhooshServer();
    }

    if (isRemoteControlEnabled && !core.remotePairing.isStarted.value) {
      core.remotePairing.startAdvertising().catchError((e, s) {
        recordError(e, s, context: 'Remote Pairing');
        core.settings.setRemoteControlEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start Remote Control pairing: $e'),
        );
      });
    }

    if (isRemoteKeyboardControlEnabled && !core.remoteKeyboardPairing.isStarted.value) {
      core.remoteKeyboardPairing.startAdvertising().catchError((e, s) {
        recordError(e, s, context: 'Remote Keyboard Pairing');
        core.settings.setRemoteKeyboardControlEnabled(false);
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_WARNING, 'Failed to start Remote Keyboard Control pairing: $e'),
        );
      });
    }
  }
}

class Local extends TrainerConnection {
  Local()
    : super(
        title: () => ConnectionMethodType.local.name.capitalize(),
        type: ConnectionMethodType.local,
        supportedActions: InGameAction.values,
      ) {
    if (core.logic.canRunAndroidService) {
      core.logic.isAndroidServiceRunning().then((isRunning) {
        core.connection.signalNotification(LogNotification('Local Control: $isRunning'));
        isStarted.value = isRunning;
        isConnected.value = isRunning;
      });
    }
  }

  final ValueNotifier<bool> _isConnected = ValueNotifier(core.settings.getLocalEnabled());
  final ValueNotifier<bool> _isStarted = ValueNotifier(core.settings.getLocalEnabled());

  @override
  ValueNotifier<bool> get isConnected => _isConnected;

  @override
  ValueNotifier<bool> get isStarted => _isStarted;

  @override
  Future<ActionResult> sendAction(KeyPair keyPair, {required bool isKeyDown, required bool isKeyUp}) async {
    return NotHandled(
      '',
      button: keyPair.buttons.firstOrNull,
    );
  }

  @override
  Widget getTile({bool small = false}) => LocalTile(small: small);
}
