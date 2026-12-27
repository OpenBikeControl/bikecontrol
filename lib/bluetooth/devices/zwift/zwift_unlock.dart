import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart' show DeviceSetupNeed;
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/pages/unlock.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/interpreter.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/bk_status_dot.dart';
import 'package:bike_control/widgets/unlock_confirm.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:prop/emulators/definitions/zwift_click_definition.dart';
import 'package:prop/prop.dart';
import 'package:protobuf/protobuf.dart' as $pb;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

// TrainerRoad hard-dials the standard Wahoo DirCon port, ignoring the mDNS SRV
// port. Reasoning in `prop` ([kWahooDirconStandardPort]).
final DirconEmulator ftmsEmulator = DirconEmulator()..preferStandardPort = bridgeServesStandardDirconPort;

/// True while [ftmsEmulator] is running WITH a trainer on it. The emulator
/// also runs for the network controller alone, so `isStarted` does not say
/// that a trainer's FTMS packet carries cadence/power. The composite has no
/// change notification, so whoever attaches/detaches a trainer definition
/// calls [refreshTrainerOnBridge].
final ValueNotifier<bool> trainerOnBridge = ValueNotifier(false);

void refreshTrainerOnBridge() {
  trainerOnBridge.value = ftmsEmulator.isStarted.value && ftmsEmulator.fitnessBike != null;
}

/// Whether the trainer bridges serve on the standard Wahoo DirCon port.
/// TrainerRoad has no entry of its own, so its riders pick "Other"; every
/// named app keeps the auto-assigned port it had before 7.0.
bool bridgeServesStandardDirconPort() => core.settings.getTrainerApp() is CustomApp;

/// Whether an unlock page is waiting for Zwift to unlock a controller through
/// the bridge. While it is, a bridged trainer is advertised under the identity
/// it has for Zwift (name and serial, see `ProxyDevice.bridgeAdvertisementName`)
/// whatever trainer app is selected, so Zwift lists it; afterwards it is back
/// to exactly what the selected trainer app paired. Change it through
/// [setZwiftUnlockInProgress], which re-advertises the bridge.
final ValueNotifier<bool> zwiftUnlockInProgress = ValueNotifier(false);

/// Begins or ends the unlock state ([zwiftUnlockInProgress]) and re-advertises
/// a running [emulator] (default: [ftmsEmulator]) when that changed the name
/// it advertises. The advertised name and TXT record are read on every
/// advertisement, so a restart is what puts the change on the wire. A failed
/// restart is recorded; the state changes regardless.
///
/// Connected controllers follow it onto or off the bridge (see
/// [ZwiftUnlock.attachesClickDefToBridge]), so a changed set of services
/// re-advertises as well.
Future<void> setZwiftUnlockInProgress(bool value, {DirconEmulator? emulator}) async {
  if (zwiftUnlockInProgress.value == value) return;
  final bridge = emulator ?? ftmsEmulator;
  final before = bridge.advertisementName;
  final servicesBefore = bridge.composite.advertiseServiceUUIDs;
  zwiftUnlockInProgress.value = value;
  final servicesChanged = !listEquals(servicesBefore, bridge.composite.advertiseServiceUUIDs);
  if (!bridge.isStarted.value || (bridge.advertisementName == before && !servicesChanged)) return;
  try {
    await bridge.restart();
  } catch (e, s) {
    recordError(e, s, context: 'Unlock bridge re-advertise');
  }
}

/// Whether the selected trainer app unlocks a Zwift Click V2 or Ride V2
/// itself once BikeControl is connected to it (Zwift, Rouvy).
///
/// Rouvy answers the controller's unlock challenge only over BikeControl's
/// controller endpoint ("Direct connection via the network"), where the
/// challenge is relayed to it. With that endpoint off, as with only the Local
/// method, nothing unlocks the controller.
bool trainerAppUnlocksZwiftControllers() {
  final app = core.settings.getTrainerApp();
  if (app == null || !app.unlocksZwiftControllers) return false;
  if (app is Rouvy) return core.logic.isZwiftMdnsEnabled;
  return true;
}

/// Whether the selected trainer app takes controller input from
/// OpenBikeControl's DirCon endpoint, which advertises
/// `_wahoo-fitness-tnp._tcp "BikeControl"`. Another BikeControl record of
/// that type under the same name collides with it: the app resolves only one
/// of the two and never lists the controller.
bool trainerAppTakesControllerOverObcDirCon() =>
    core.settings.getTrainerApp()?.supports(AppConnectionMethod.obpDirCon) ?? false;

/// Whether a closing unlock page stops the bridge [emulator] (default:
/// [ftmsEmulator]). Only one the page started itself, that serves nothing but
/// the controller being unlocked, and only while the selected app takes the
/// controller over DirCon: such a bridge advertises as "BikeControl" too
/// (see [trainerAppTakesControllerOverObcDirCon]). A bridge serving a trainer
/// keeps its own name and keeps running.
bool unlockBridgeStopsOnClose({required bool startedByPage, DirconEmulator? emulator}) {
  final bridge = emulator ?? ftmsEmulator;
  return startedByPage &&
      trainerAppTakesControllerOverObcDirCon() &&
      bridge.composite.children.isNotEmpty &&
      bridge.composite.children.every((c) => c is ZwiftClickDefinition);
}

/// The blog post that explains why these controllers need unlocking.
const zwiftUnlockBlogUrl = 'https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps/';

/// How long a stored unlock is believed after the controller connects without
/// a button press coming through — see [ZwiftUnlock.isUnlockedForStatus].
/// The same minute the "confirm by pressing a button" countdown asks for.
const zwiftUnlockProofWindow = Duration(minutes: 1);

/// How long after connecting a locked controller may still send presses: Zwift's
/// lock lets the first minute or so through (hence "Restart device every
/// minute"). A press later than this on one connection proves an unlock, also
/// one BikeControl did not see — see [ZwiftUnlock.handleButtonsClicked].
const zwiftLockedPressWindow = Duration(minutes: 2);

/// How long a controller stays disconnected when it is connected again for a
/// new unlock challenge: the platform's "disconnected" comes in late, and must
/// not land on the new connection.
Duration zwiftReconnectPause = const Duration(seconds: 2);

/// How old an unlock challenge may be when Rouvy connects and still be
/// answered. A Click V2 answered within a second was unlocked; answered after
/// 38 s it stayed locked, and only asked again about 15 minutes later
/// (support chat 5d263f85). In between is an estimate.
Duration rouvyChallengeWindow = const Duration(seconds: 10);

/// How much longer the challenge stays on offer, for a Rouvy that connected
/// within [rouvyChallengeWindow] to get through its handshake.
Duration rouvyHandshakeTime = const Duration(seconds: 5);

/// The least time between two reconnects for a new challenge.
Duration zwiftChallengeRestartInterval = const Duration(minutes: 2);

/// How long the bridge keeps a controller's place after its Bluetooth link
/// dropped. Taking it off restarts the bridge, which drops the trainer app's
/// connection; a flaky link that drops and comes back within this time costs
/// the trainer app nothing.
Duration zwiftClickDefParkTime = const Duration(seconds: 60);

/// Restarts the bridge so a connected trainer app connects again and starts
/// the controller. Replaceable so tests can count restarts.
@visibleForTesting
Future<void> Function() restartZwiftBridge = () => ftmsEmulator.restart();

/// Definitions of controllers whose link dropped, by device id, each with the
/// timer that takes it off the bridge if the controller stays away.
final Map<String, ({ZwiftClickDefinition def, Timer timer})> _parkedClickDefs = {};

/// A controller's definition on the bridge, which goes quiet while the
/// controller is away: Zwift keeps writing to it (it re-sends RideOn every few
/// seconds), and with the link gone those writes have nowhere to go.
class _ParkableClickDefinition extends ZwiftClickDefinition {
  _ParkableClickDefinition({
    required super.services,
    required super.isUnlocked,
    required super.alreadyUnlocked,
    required super.waiting,
    required super.isStarted,
    required super.connectionDate,
    required super.vendorMessage,
    required super.device,
    required super.data,
    super.unlockKeyPrefix,
  });

  /// Its controller's link dropped. A connection that comes back gets a new
  /// definition, so a parked one is never woken up again.
  bool parked = false;

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) {
    if (parked) return;
    super.onWriteRequest(characteristicUUID, characteristicData);
  }

  @override
  Future<Uint8List>? onReadRequest(String characteristicUUID) {
    if (parked) return Future.value(Uint8List(0));
    return super.onReadRequest(characteristicUUID);
  }
}

void _parkClickDef(String deviceId, ZwiftClickDefinition def) {
  if (def is _ParkableClickDefinition) def.parked = true;
  final previous = _parkedClickDefs.remove(deviceId);
  previous?.timer.cancel();
  if (previous != null && !identical(previous.def, def)) ftmsEmulator.composite.detach(previous.def);
  _parkedClickDefs[deviceId] = (def: def, timer: Timer(zwiftClickDefParkTime, () => _releaseParkedClickDef(deviceId)));
}

/// The definition parked for [deviceId], now no longer parked: the controller
/// is back and its new connection takes the place.
ZwiftClickDefinition? _takeParkedClickDef(String deviceId) {
  final parked = _parkedClickDefs.remove(deviceId);
  parked?.timer.cancel();
  return parked?.def;
}

/// The controller stayed away: its definition leaves the bridge, and the bridge
/// stops when it was all it served.
Future<void> _releaseParkedClickDef(String deviceId) async {
  final def = _takeParkedClickDef(deviceId);
  if (def == null) return;
  await ftmsEmulator.detachDefinition(def).catchError((Object e, StackTrace s) {
    recordError(e, s, context: 'ZwiftUnlock.releaseParkedClickDef');
  });
  _stopBridgeIfUnused();
}

/// Takes every parked definition off the bridge composite at once, without a
/// restart: whoever calls it re-advertises the bridge (a trainer-app change).
void releaseParkedClickDefs() {
  for (final id in List.of(_parkedClickDefs.keys)) {
    final def = _takeParkedClickDef(id);
    if (def != null) ftmsEmulator.composite.detach(def);
  }
}

/// Stops the shared emulator if nothing else lives in its composite and no
/// unlockable controller other than [except] is still connected. Checks
/// hasNothingToServe rather than composite.children.isEmpty directly for the
/// same reason ProxyDevice._stopFtmsEmulatorIfUnused does: a SensorDefinition
/// riding along must not, on its own, be the reason the bridge looks in use.
void _stopBridgeIfUnused({ZwiftUnlock? except}) {
  final anotherUnlockable = core.connection.devices.any(
    (d) => d is ZwiftUnlock && d.usesZwiftUnlock && !identical(d, except),
  );
  if (ftmsEmulator.hasNothingToServe && ftmsEmulator.isStarted.value && !anotherUnlockable) {
    ftmsEmulator.stop();
  }
}

/// The unlock-with-Zwift capability shared by every Zwift controller that Zwift
/// locks to its own app: the Zwift Click V2 and the Zwift Ride V2.
///
/// Owns the unlock state (live notifiers plus the persisted 24-hour window),
/// the bridge definition Zwift unlocks the controller through, the gated
/// handshake and the unlock status lines. Everything is dormant unless
/// [usesZwiftUnlock] is true, so a plain Zwift Ride (or a Click V2 right puck)
/// that merely inherits it behaves exactly as before.
mixin ZwiftUnlock on ZwiftDevice {
  /// Whether the unlock machinery runs for this device right now: the bridge
  /// definition, the gated handshake and the routing of notifications through
  /// the shared emulator.
  bool get usesZwiftUnlock => false;

  /// Whether the rider has to unlock this controller with Zwift — the
  /// capability the UI keys on (home chain step, status lines, unlock page).
  /// Usually the same as [usesZwiftUnlock]; the Click V2 left puck narrows it
  /// to the unlock-with-Zwift mode. Never while Zwift or Rouvy is selected:
  /// they unlock it themselves once BikeControl is connected to them, so there
  /// is nothing for the rider to do.
  bool get requiresZwiftUnlock => usesZwiftUnlock && !trainerAppUnlocksZwiftControllers();

  /// Whether this controller offers the Click V2 unlock modes (right side
  /// only, restart every minute). Only the Click V2 does; a Zwift Ride V2
  /// always unlocks with Zwift.
  bool get offersUnlockModes => false;

  /// Whether this is a Zwift Ride V2 — see [ZwiftRide.isRideV2].
  bool get isRideV2 => false;

  /// Namespace of the persisted unlock timestamp, so each controller family
  /// keeps its own 24-hour window.
  String get unlockKeyPrefix => 'clickV2';

  /// Where "why is this needed?" links to for this controller.
  String get unlockHelpUrl => zwiftUnlockBlogUrl;

  /// When the controller last sent the RideOn response — see [ZwiftRide].
  DateTime? get initializationTime;
  set initializationTime(DateTime? value);

  Future<void> sendCommandBuffer(Uint8List buffer);

  Future<void> sendCommand(Opcode opCode, $pb.GeneratedMessage? message);

  /// Unlock-flow state owned by the device itself, not the shared emulator.
  final ValueNotifier<bool> isUnlocked = ValueNotifier(false);
  final ValueNotifier<bool> alreadyUnlocked = ValueNotifier(false);
  final ValueNotifier<bool> waiting = ValueNotifier(false);

  /// When this device was created. Used by the unlock page to compute timeouts.
  DateTime? connectionDate = DateTime.now();

  /// Set when the controller connected with its Zwift service hidden, i.e.
  /// Zwift has it locked right now. Reset on every connect.
  bool unlockServiceHidden = false;

  ZwiftClickDefinition? _clickDef;
  ZwiftClickDefinition? get clickDef => _clickDef;

  /// The unlock challenge captured on this connection, if any. The controller
  /// sends one per connection and takes an answer to that one only.
  Uint8List? _vendorMessage;

  /// When [_vendorMessage] came in.
  DateTime? _challengeAt;

  @visibleForTesting
  void debugSetChallengeAt(DateTime at) => _challengeAt = at;

  /// Set while the controller is connected again for a new challenge: its
  /// definition then stays on the bridge, so the trainer app does not see the
  /// bridge change twice.
  bool _restartingForChallenge = false;

  DateTime? _lastChallengeRestart;

  /// Ends [leavesHandshakeToZwift] when Zwift does not come back.
  Timer? _handshakeFallbackTimer;

  /// When this connection was set up, and the last press that came through.
  DateTime? _servicesReadyAt;
  DateTime? _lastPressAt;

  /// Whether the controller is not started by BikeControl right now: starting
  /// it makes it send its only challenge of this connection, which has to wait
  /// until Zwift is there to answer it. Zwift starts it itself.
  bool get leavesHandshakeToZwift => _handshakeFallbackTimer != null && !isUnlocked.value;

  /// A locked controller goes silent a minute after it was started, so a press
  /// after that means it is unlocked.
  bool get _pressProvesUnlock {
    final ready = _servicesReadyAt;
    final press = _lastPressAt;
    return ready != null && press != null && press.difference(ready) > zwiftUnlockProofWindow * 1.5;
  }

  /// Zwift wants to unlock the controller, but its challenge went out before
  /// Zwift was there (see [ZwiftClickDefinition.onChallengeSpent]).
  ///
  /// Only when a Zwift may be the one asking: the selected app unlocks Zwift
  /// controllers, or an unlock page is waiting for Zwift. MyWhoosh speaks the
  /// Zwift protocol to a bridged trainer too, and its RideOn reaches this
  /// definition on the same bridge, but it never unlocks a controller: the
  /// reconnect would only leave the controller's start to a Zwift that is not
  /// there (support chat ca79585c).
  bool _onChallengeSpent() {
    if (!isConnected || _restartingForChallenge || _pressProvesUnlock) return false;
    if (!trainerAppUnlocksZwiftControllers() && !zwiftUnlockInProgress.value) return false;
    final now = DateTime.now();
    final last = _lastChallengeRestart;
    // Long enough for Zwift to come back to the bridge and unlock it.
    if (last != null && now.difference(last) < zwiftChallengeRestartInterval) return false;
    _lastChallengeRestart = now;
    _restartForFreshChallenge().catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.restartForFreshChallenge');
    });
    return true;
  }

  /// Rouvy connected to the controller endpoint. BikeControl started the
  /// controller when it connected, so its challenge may be too old by now:
  /// Rouvy's answer to it would not unlock it, and the controller would not ask
  /// again for minutes (see [rouvyChallengeWindow]). Then the old challenge is
  /// held back and the controller connected again, so that a new one goes to
  /// this Rouvy.
  void _onRouvyConnectionChanged() {
    if (!core.rouvyMdnsEmulator.isConnected.value) return;
    // Its start was held back for Rouvy (see [holdsStartForRouvy]): now its
    // challenge goes to this Rouvy while it is fresh.
    if (_waitsForRouvy) {
      _waitsForRouvy = false;
      if (isConnected && !_restartingForChallenge && !isUnlocked.value) {
        setupHandshake().catchError((Object e, StackTrace s) {
          recordError(e, s, context: '$runtimeType.startForRouvy');
        });
      }
      return;
    }
    if (!_relaysUnlockThroughRouvy || isUnlocked.value || _vendorMessage == null || !_challengeTooOldForRouvy) return;
    // Before Rouvy's handshake, which would fetch it.
    core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    if (!isConnected || _restartingForChallenge || _pressProvesUnlock) return;
    final now = DateTime.now();
    final last = _lastChallengeRestart;
    final wait = last == null ? Duration.zero : zwiftChallengeRestartInterval - now.difference(last);
    _rouvyRestartTimer?.cancel();
    if (wait > Duration.zero) {
      _rouvyRestartTimer = Timer(wait, _onRouvyConnectionChanged);
      return;
    }
    _lastChallengeRestart = now;
    actionStreamInternal.add(LogNotification('$this: unlock challenge too old for Rouvy, connecting again'));
    _restartForFreshChallenge(leaveStartToZwift: false).catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.restartForRouvy');
    });
  }

  bool get _challengeTooOldForRouvy {
    final at = _challengeAt;
    return at != null && DateTime.now().difference(at) > rouvyChallengeWindow;
  }

  /// Reconnects for a Rouvy that came back within [zwiftChallengeRestartInterval].
  Timer? _rouvyRestartTimer;

  /// Takes a challenge Rouvy did not fetch in time off the endpoint.
  Timer? _challengeExpiryTimer;

  bool _followsRouvyConnection = false;

  /// Listen to Rouvy's connection while this controller is connected.
  void _followRouvyConnection(bool follow) {
    if (follow == _followsRouvyConnection) return;
    _followsRouvyConnection = follow;
    if (follow) {
      core.rouvyMdnsEmulator.isConnected.addListener(_onRouvyConnectionChanged);
    } else {
      core.rouvyMdnsEmulator.isConnected.removeListener(_onRouvyConnectionChanged);
    }
  }

  /// Connects the controller again for a new challenge. For Zwift it is not
  /// started, so the challenge of the new connection goes to Zwift; for Rouvy
  /// ([leaveStartToZwift] false) BikeControl starts it as on any connect and
  /// relays the new challenge to the Rouvy that is now connected.
  Future<void> _restartForFreshChallenge({bool leaveStartToZwift = true}) async {
    _restartingForChallenge = true;
    _handshakeFallbackTimer?.cancel();
    _handshakeFallbackTimer = leaveStartToZwift ? Timer(const Duration(seconds: 90), _takeHandshakeBack) : null;
    try {
      await core.connection.disconnect(this, forget: false, persistForget: false, keepInList: true);
      await Future<void>.delayed(zwiftReconnectPause);
      // Removed by the rider meanwhile.
      if (!core.connection.devices.contains(this)) return;
      await core.connection.connectDevice(this);
      actionStreamInternal.add(
        LogNotification('$this: ${isConnected ? 'connected again' : 'not connected again'} for a new unlock challenge'),
      );
    } catch (_) {
      _restartingForChallenge = false;
      // Gone for good until it is found again, like any dropped controller.
      await core.connection.disconnect(this, forget: false, persistForget: false, dropped: true);
      unawaited(core.connection.performScanning());
      rethrow;
    } finally {
      _restartingForChallenge = false;
      if (!isConnected) {
        _endHandshakeLeftToZwift();
        await _detachClickDef();
      }
    }
  }

  void _endHandshakeLeftToZwift() {
    _handshakeFallbackTimer?.cancel();
    _handshakeFallbackTimer = null;
  }

  /// Zwift did not unlock the controller: start it as on any other connect.
  void _takeHandshakeBack() {
    if (_handshakeFallbackTimer == null) return;
    _endHandshakeLeftToZwift();
    if (_restartingForChallenge || !isConnected || isUnlocked.value) return;
    setupHandshake().catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.takeHandshakeBack');
    });
  }

  Future<void> _detachClickDef() async {
    final def = _clickDef;
    if (def == null) return;
    _clickDef = null;
    await ftmsEmulator.detachDefinition(def).catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.detach');
    });
  }

  void _onUnlockInProgressChanged() {
    _followBridgeMembership();
    if (!zwiftUnlockInProgress.value) _takeHandshakeBack();
  }

  /// Test seam — [_clickDef] is normally built during the BLE connect flow.
  @visibleForTesting
  void debugSetClickDef(ZwiftClickDefinition def) {
    _clickDef = def;
    _listenForUnlock();
  }

  void _listenForUnlock() {
    _followUnlockInProgress(true);
    _followRouvyConnection(true);
    if (_listensForUnlock) return;
    _listensForUnlock = true;
    isUnlocked.addListener(_leaveBridgeOnceUnlocked);
  }

  bool _followsUnlockInProgress = false;

  /// [zwiftUnlockInProgress] is global: listen while this controller is
  /// connected, and let go of it on disconnect.
  void _followUnlockInProgress(bool follow) {
    if (follow == _followsUnlockInProgress) return;
    _followsUnlockInProgress = follow;
    if (follow) {
      zwiftUnlockInProgress.addListener(_onUnlockInProgressChanged);
    } else {
      zwiftUnlockInProgress.removeListener(_onUnlockInProgressChanged);
    }
  }

  /// Puts the definition on or takes it off the shared composite to match
  /// [_clickDefBelongsOnBridge]. Composite-only: whoever changed the rule
  /// re-advertises the bridge.
  void _followBridgeMembership() {
    final def = _clickDef;
    if (def == null) return;
    final attached = ftmsEmulator.composite.children.contains(def);
    if (_clickDefBelongsOnBridge && !attached) {
      ftmsEmulator.composite.attach(def);
    } else if (!_clickDefBelongsOnBridge && attached) {
      ftmsEmulator.composite.detach(def);
    }
  }

  /// Whether this controller's definition rides on the shared bridge composite.
  ///
  /// Zwift wants the controller co-located with the trainer on one endpoint.
  /// Rouvy is the opposite: it refuses to pair a trainer bridge that carries a
  /// controller service alongside the trainer (the pairing dialog spins
  /// forever), and it takes its controller input from the standalone
  /// controller endpoint, where this controller is served anyway.
  ///
  /// An app that reads no controller input at all (Kinomap, FulGaz) only
  /// pairs the bridge as a Bluetooth trainer. The controller's Wahoo and Zwift
  /// UUIDs would leave the advertisement no room for the bridge's name, and
  /// such an app never lists it (support chat e80d85b7). There the controller
  /// joins the bridge only while it is unlocked through Zwift.
  bool get attachesClickDefToBridge {
    final app = core.settings.getTrainerApp();
    if (app is Rouvy) return false;
    if (app != null && !app.receivesButtonEvents) return zwiftUnlockInProgress.value;
    return true;
  }

  /// Whether the controller itself should be on the bridge right now. Only
  /// while it still needs unlocking: while it is there, it answers the
  /// trainer app as itself (a Click V2 is a "Zwift Click"), standing in for
  /// BikeControl's own Zwift Ride — whose paddles and D-pad are what the
  /// mapped actions are sent as. Once this session has seen it unlocked it
  /// comes off again — not on the stored unlock time alone, which outlives a
  /// controller that was switched off and is locked again.
  bool get _clickDefBelongsOnBridge => attachesClickDefToBridge && !isUnlocked.value;

  bool _listensForUnlock = false;

  /// Takes the controller off the bridge the moment it is unlocked, which
  /// brings BikeControl's own controller back (see [_clickDefBelongsOnBridge]).
  void _leaveBridgeOnceUnlocked() {
    final def = _clickDef;
    if (def == null || !isUnlocked.value || !ftmsEmulator.composite.children.contains(def)) return;
    ftmsEmulator.detachDefinition(def).catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.leaveBridgeOnceUnlocked');
    });
  }

  /// React to a trainer-app change while this controller is connected: put its
  /// definition on or take it off the shared composite to match
  /// [attachesClickDefToBridge]. Composite-only, like
  /// [ProxyDevice.onTrainerAppChanged] — the caller re-advertises the shared
  /// emulator once after reconciling every device.
  void onTrainerAppChanged() {
    if (_relaysUnlockThroughRouvy) {
      _offerChallengeToRouvy();
      if (_vendorMessage == null && !leavesHandshakeToZwift && !unlockServiceHidden) {
        _startForRouvy().catchError((Object e, StackTrace s) {
          recordError(e, s, context: '$runtimeType.startForRouvy');
        });
      }
    } else {
      core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    }
    _followBridgeMembership();
  }

  /// Whether the unlock runs through the trainer app's controller endpoint
  /// instead of the bridge: Rouvy unlocks the controller itself, but talks to
  /// BikeControl's controller endpoint, not to the controller. So the
  /// controller's challenge is relayed there and Rouvy's answer back.
  bool get _relaysUnlockThroughRouvy => usesZwiftUnlock && core.settings.getTrainerApp() is Rouvy;

  /// Hands the captured challenge to the Rouvy endpoint while still locked.
  void _offerChallengeToRouvy() {
    final challenge = _vendorMessage;
    if (challenge == null || isUnlocked.value || !_relaysUnlockThroughRouvy || _challengeTooOldForRouvy) return;
    actionStreamInternal.add(LogNotification('$this: unlock challenge handed to Rouvy'));
    core.rouvyMdnsEmulator.relayUnlockChallenge(challenge, onReply: _onRouvyUnlockReply);
    _challengeExpiryTimer?.cancel();
    _challengeExpiryTimer = Timer(
      rouvyChallengeWindow + rouvyHandshakeTime,
      () => core.rouvyMdnsEmulator.expireUnlockChallenge(_onRouvyUnlockReply),
    );
  }

  /// Rouvy's answer to the relayed challenge (`ff 04 …`): written to the
  /// controller as the bridge writes Zwift's. The long form unlocks it — the
  /// same rule [ZwiftClickDefinition] applies to Zwift's answer. The controller
  /// is already started (BikeControl ran RideOn for Rouvy before the challenge
  /// went out), so its live session is unlocked in place and the presses flow.
  void _onRouvyUnlockReply(Uint8List reply) {
    _forwardRouvyUnlockReply(reply).catchError((Object e, StackTrace s) {
      recordError(e, s, context: '$runtimeType.rouvyUnlockReply');
    });
  }

  Future<void> _forwardRouvyUnlockReply(Uint8List reply) async {
    actionStreamInternal.add(LogNotification('$this: unlock answer from Rouvy (${reply.length} bytes)'));
    await sendCommandBuffer(reply);
    // Opcode, then at least 10 bytes of vendor message.
    if (reply.length < 11 || isUnlocked.value) return;
    isUnlocked.value = true;
    propPrefs.setZwiftClickV2LastUnlock(scanResult.deviceId, DateTime.now(), keyPrefix: unlockKeyPrefix);
    propPrefs.setNotSureIfUnlocked(scanResult.deviceId, false, keyPrefix: unlockKeyPrefix);
    core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    // No RideOn here: it would restart the controller and lock it again.
  }

  /// Whether the controller was successfully unlocked within the last 24
  /// hours, according to persistent storage. Distinct from [isUnlocked] which
  /// holds the live session-unlock notifier.
  bool get isPersistedUnlocked {
    if (unlockServiceHidden) return false;
    final lastUnlock = propPrefs.getZwiftClickV2LastUnlock(scanResult.deviceId, keyPrefix: unlockKeyPrefix);
    if (lastUnlock == null) {
      return false;
    }
    return lastUnlock > DateTime.now().subtract(const Duration(days: 1));
  }

  /// Whether the controller is reported as unlocked: in the status line, the
  /// home chain and [setupNeed].
  ///
  /// A stored unlock ([isPersistedUnlocked]) is only a guess. It outlives a
  /// controller that was switched off and is locked again, and "Mark as
  /// Unlocked" stores one without BikeControl ever seeing the unlock. Such a
  /// controller connects normally but never sends a press. So the stored
  /// unlock is believed for [zwiftUnlockProofWindow] after connecting; past
  /// that, only a press that came through on this connection, or Zwift (or
  /// Rouvy) unlocking it, keeps it reported as unlocked.
  bool get isUnlockedForStatus {
    if (!isPersistedUnlocked) return false;
    if (isUnlocked.value || _pressSeenThisConnection) return true;
    final since = _unlockProofSince;
    return since == null || DateTime.now().isBefore(since.add(zwiftUnlockProofWindow));
  }

  /// The stored unlock ran out of its benefit of the doubt without a press:
  /// reported as not unlocked, but one button press is all it may take. A
  /// rider who spends a few minutes starting the trainer app before touching
  /// the shifters is here with a controller that works.
  bool get unlockAwaitsPress => isPersistedUnlocked && !isUnlockedForStatus;

  /// A button press came through since the last connect.
  bool _pressSeenThisConnection = false;

  /// When the stored unlock started being given the benefit of the doubt.
  DateTime? _unlockProofSince;
  Timer? _unlockProofTimer;

  /// Starts the [zwiftUnlockProofWindow]: forgets earlier presses and rebuilds
  /// the status once the window runs out, so a controller that stayed silent
  /// turns to locked on screen without the rider doing anything.
  void _startUnlockProof(DateTime at) {
    _pressSeenThisConnection = false;
    _unlockProofSince = at;
    _unlockProofTimer?.cancel();
    final remaining = at.add(zwiftUnlockProofWindow).difference(DateTime.now());
    // Without a stored unlock it is reported as locked already; nothing to flip.
    if (remaining <= Duration.zero || !isPersistedUnlocked) return;
    _unlockProofTimer = Timer(remaining + const Duration(milliseconds: 100), () => core.connection.signalChange(this));
  }

  @visibleForTesting
  void debugStartUnlockProof(DateTime at) => _startUnlockProof(at);

  bool get isLikelyUnlocked {
    return propPrefs.notSureIfUnlocked(scanResult.deviceId, keyPrefix: unlockKeyPrefix);
  }

  /// When the current unlock runs out, or null if this controller was never
  /// unlocked. Exposed so callers outside this file (the home chain's unlock
  /// step) can show the deadline without reaching into `propPrefs` themselves.
  DateTime? get unlockedUntil {
    final lastUnlock = propPrefs.getZwiftClickV2LastUnlock(scanResult.deviceId, keyPrefix: unlockKeyPrefix);
    return lastUnlock?.add(const Duration(days: 1));
  }

  /// The rider says the controller is unlocked although BikeControl did not
  /// see it happen. Recorded as a best guess ([isLikelyUnlocked]).
  void markUnlockedManually() {
    _endHandshakeLeftToZwift();
    propPrefs.setZwiftClickV2LastUnlock(scanResult.deviceId, DateTime.now(), keyPrefix: unlockKeyPrefix);
    propPrefs.setNotSureIfUnlocked(scanResult.deviceId, true, keyPrefix: unlockKeyPrefix);
    // The rider's word earns the same minute to prove it with a press.
    _startUnlockProof(DateTime.now());
  }

  /// Called instead of failing when a controller using the Zwift unlock
  /// connects with its Zwift service hidden. Return true when handled — the
  /// connect then completes and the controller shows as locked.
  bool handleHiddenUnlockService() => false;

  /// Sends RideOn without the unlock gate, e.g. after "mark as unlocked".
  Future<void> sendRideOn() => super.setupHandshake();

  @override
  Future<void> setupHandshake() async {
    if (!usesZwiftUnlock) return super.setupHandshake();
    if (leavesHandshakeToZwift) return;
    final hasScript = await DeviceScriptService.instance.hasCustomScript(runtimeType.toString());
    if (isPersistedUnlocked || hasScript) {
      _startedThisConnection = true;
      super.setupHandshake();
      await sendCommandBuffer(Uint8List.fromList([0xFF, 0x04, 0x00]));
    } else if (_relaysUnlockThroughRouvy) {
      await _startForRouvy();
    }
  }

  /// Whether BikeControl sent this connection's RideOn. A controller sends its
  /// unlock challenge only once started, and only once per connection.
  bool _startedThisConnection = false;

  /// Whether this connection's start is held back until Rouvy connects.
  bool _waitsForRouvy = false;

  /// Whether a locked controller's start waits for Rouvy, called by the
  /// handshake before it starts the controller. A started controller sends
  /// its challenge a few seconds later, once more about 15 s after that, and
  /// then no more; Rouvy's answer to one half a minute old does not unlock
  /// it. Started before Rouvy is connected, it is left with nothing Rouvy can
  /// answer (support chat 8fd2f690), so Rouvy connecting starts it instead
  /// (see [_onRouvyConnectionChanged]).
  @protected
  bool holdsStartForRouvy() {
    if (!_relaysUnlockThroughRouvy || isUnlocked.value || isPersistedUnlocked) return false;
    // Without the controller endpoint Rouvy never connects to wait for.
    if (!trainerAppUnlocksZwiftControllers() || core.rouvyMdnsEmulator.isConnected.value) return false;
    if (!_waitsForRouvy) actionStreamInternal.add(LogNotification('$this: waiting for Rouvy before starting it'));
    _waitsForRouvy = true;
    return true;
  }

  /// Starts a locked controller so that its challenge goes to Rouvy. Rouvy
  /// never starts the controller itself: BikeControl's controller endpoint
  /// answers Rouvy's RideOn, so without this the controller stays silent, no
  /// challenge is relayed and it stays locked.
  Future<void> _startForRouvy() async {
    if (_startedThisConnection || !isConnected || isUnlocked.value || customService == null) return;
    if (holdsStartForRouvy()) return;
    _startedThisConnection = true;
    await sendRideOn();
  }

  @override
  Future<void> handleServices(List<BleService> services) async {
    if (!usesZwiftUnlock) return super.handleServices(services);

    // Clear stale unlock-state notifiers so a reconnect doesn't show
    // leftover "already unlocked" / "waiting" from a previous attempt.
    isUnlocked.value = false;
    alreadyUnlocked.value = false;
    waiting.value = false;
    unlockServiceHidden = false;
    _vendorMessage = null;
    _challengeAt = null;
    _startedThisConnection = false;
    _waitsForRouvy = false;
    _lastPressAt = null;
    _servicesReadyAt = DateTime.now();
    if (_restartingForChallenge) connectionDate = _servicesReadyAt;
    _startUnlockProof(DateTime.now());

    final hasCustomService = services.any(
      (service) =>
          service.uuid == ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID.toLowerCase() ||
          service.uuid == ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID.toLowerCase(),
    );
    if (!hasCustomService && handleHiddenUnlockService()) {
      unlockServiceHidden = true;
      return;
    }

    // Back after its link dropped: the definition that kept its place on the
    // bridge hands it to this connection.
    final parked = _restartingForChallenge ? null : _takeParkedClickDef(scanResult.deviceId);
    final replaced = _restartingForChallenge ? _clickDef : parked;
    final def = _ParkableClickDefinition(
      services: services,
      device: scanResult,
      data: ftmsEmulator.data,
      vendorMessage: null,
      isUnlocked: isUnlocked,
      alreadyUnlocked: alreadyUnlocked,
      waiting: waiting,
      isStarted: ftmsEmulator.isStarted,
      connectionDate: connectionDate ?? DateTime.now(),
      unlockKeyPrefix: unlockKeyPrefix,
    );
    def.onChallengeSpent = () => identical(_clickDef, def) && _onChallengeSpent();
    _clickDef = def;

    // Attach the definition to the shared emulator. If a trainer is already
    // running in VS mode its FBD will already be in the composite; if not the
    // emulator starts standalone so Zwift sees the controller right away.
    //
    // Not for Rouvy: it refuses to pair a trainer bridge that carries a
    // controller service alongside the trainer — the pairing dialog spins
    // forever — and it takes its controller input from the standalone
    // controller endpoint instead, where this controller is already served.
    final takesOver = replaced != null && ftmsEmulator.composite.children.contains(replaced);
    final replacedOnBridge = takesOver && _clickDefBelongsOnBridge;
    if (replacedOnBridge) {
      ftmsEmulator.composite.detach(replaced);
      ftmsEmulator.composite.attach(def);
    } else if (takesOver) {
      await ftmsEmulator.detachDefinition(replaced).catchError((Object e, StackTrace s) {
        recordError(e, s, context: '$runtimeType.detach');
      });
    } else if (_clickDefBelongsOnBridge) {
      await ftmsEmulator.attachDefinition(def).catchError((Object e, StackTrace s) {
        recordError(e, s, context: '$runtimeType.attachClickDef');
      });
    }
    _listenForUnlock();

    await super.handleServices(services);

    // Zwift is still connected to the bridge as it was before. Only a new
    // connection makes it start the controller, and so get its challenge.
    // A controller back from a dropped link needs that only while it is
    // locked and Zwift is there: unlocked, BikeControl starts it itself, and a
    // Zwift that connects later starts it then. Another app on the bridge
    // (MyWhoosh) never answers the challenge, so a restart would only drop
    // its trainer connection, once a minute with the restart workaround.
    final zwiftOnBridge = trainerAppUnlocksZwiftControllers() || zwiftUnlockInProgress.value;
    final zwiftMustStartIt =
        parked == null || (zwiftOnBridge && ftmsEmulator.isConnected.value && !isPersistedUnlocked);
    if (replacedOnBridge && zwiftMustStartIt) {
      await restartZwiftBridge().catchError((Object e, StackTrace s) {
        recordError(e, s, context: '$runtimeType.restartBridge');
      });
    }
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (!usesZwiftUnlock) return super.processCharacteristic(characteristic, bytes);

    // Capture the controller's challenge: Rouvy gets it relayed, and the bridge
    // has to know that it went out.
    final opCode = bytes.isNotEmpty ? Opcode.valueOf(bytes[0]) : null;

    if (characteristic.toUpperCase() == FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID &&
        bytes.length >= 2 &&
        opCode == Opcode.VENDOR_MESSAGE &&
        bytes[1] == 0x03) {
      _vendorMessage = Uint8List.fromList(bytes);
      _challengeAt = DateTime.now();
      _clickDef?.vendorMessage = _vendorMessage;
      if (isUnlocked.value && _relaysUnlockThroughRouvy) {
        // Only a locked controller asks: Rouvy's answer did not unlock it.
        actionStreamInternal.add(LogNotification('$this: still locked after the unlock answer from Rouvy'));
        isUnlocked.value = false;
      }
      _offerChallengeToRouvy();
    }

    final def = _clickDef;
    if (def == null || !ftmsEmulator.composite.children.contains(def)) {
      // Off the bridge (unlocked, or not attached for this app): nothing on it
      // speaks for the controller, and every other definition there would
      // forward the raw frame to the trainer app on top of the mapped action.
      await super.processCharacteristic(characteristic, bytes);
    } else if (opCode == Opcode.CONTROLLER_NOTIFICATION) {
      ftmsEmulator.processCharacteristic(characteristic, bytes);
      super.processCharacteristic(characteristic, bytes);
    } else {
      final processed = ftmsEmulator.processCharacteristic(characteristic, bytes);
      if (!processed) {
        await super.processCharacteristic(characteristic, bytes);
      }
    }
    if (bytes.startsWith(startCommand)) {
      initializationTime = DateTime.now();
    }
  }

  @override
  Future<void> handleButtonsClicked(List<ControllerButton>? buttonsClicked, {bool longPress = false}) async {
    super.handleButtonsClicked(buttonsClicked, longPress: longPress);
    if (!usesZwiftUnlock) return;

    if (buttonsClicked != null && buttonsClicked.isNotEmpty) _lastPressAt = DateTime.now();
    if (buttonsClicked != null && buttonsClicked.isNotEmpty && !_pressSeenThisConnection) {
      _pressSeenThisConnection = true;
      _unlockProofTimer?.cancel();
      core.connection.signalChange(this);
    }

    if (isLikelyUnlocked && initializationTime != null) {
      if (initializationTime!.add(const Duration(minutes: 1)).isBefore(DateTime.now())) {
        propPrefs.setNotSureIfUnlocked(scanResult.deviceId, false, keyPrefix: unlockKeyPrefix);
      }
    }

    // Unlocked straight in the Zwift app while BikeControl was closed: nothing
    // stored, yet presses come through long after a locked one would have
    // stopped. Record it — when Zwift unlocked it is a guess, so "likely" —
    // instead of calling it locked and sending the rider back to Zwift.
    // The free minute runs from when the controller was started, which may be
    // long after it connected.
    final startedAt = initializationTime;
    final connectedAt = startedAt != null && _unlockProofSince != null && startedAt.isAfter(_unlockProofSince!)
        ? startedAt
        : _unlockProofSince;
    if (buttonsClicked != null &&
        buttonsClicked.isNotEmpty &&
        requiresZwiftUnlock &&
        !unlockServiceHidden &&
        !isPersistedUnlocked &&
        connectedAt != null &&
        DateTime.now().isAfter(connectedAt.add(zwiftLockedPressWindow))) {
      final now = DateTime.now();
      propPrefs.setZwiftClickV2LastUnlock(scanResult.deviceId, now, keyPrefix: unlockKeyPrefix);
      propPrefs.setNotSureIfUnlocked(scanResult.deviceId, true, keyPrefix: unlockKeyPrefix);
      core.connection.signalChange(this);
    }
  }

  @override
  Future<void> disconnect() async {
    _unlockProofTimer?.cancel();
    _rouvyRestartTimer?.cancel();
    _challengeExpiryTimer?.cancel();
    core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    _followUnlockInProgress(false);
    _followRouvyConnection(false);
    if (!_restartingForChallenge) _endHandshakeLeftToZwift();
    if (!_restartingForChallenge && (usesZwiftUnlock || _clickDef != null)) {
      final def = _clickDef;
      // The link dropped (a disconnect on purpose comes in while still
      // connected): the definition keeps its place on the bridge for a while,
      // so a controller that comes right back does not restart the bridge and
      // drop the trainer app's connection, once on leaving and again on return.
      if (def != null && !isConnected && ftmsEmulator.composite.children.contains(def)) {
        _clickDef = null;
        _parkClickDef(scanResult.deviceId, def);
      } else {
        await _detachClickDef();
        _stopBridgeIfUnused(except: this);
      }
    }
    await super.disconnect();
  }

  /// Locked while it is here to be unlocked — the same rule as
  /// [unlockWarnings]: out of reach there is nothing to unlock, and the store
  /// boards stage a finished setup.
  @override
  DeviceSetupNeed? get setupNeed {
    if (!requiresZwiftUnlock || !isConnected || screenshotMode) return null;
    if (isUnlockedForStatus) return null;
    return unlockAwaitsPress ? DeviceSetupNeed.confirmUnlock : DeviceSetupNeed.unlock;
  }

  @override
  Future<void> openSetup(BuildContext context) async {
    final need = setupNeed;
    if (need != DeviceSetupNeed.unlock && need != DeviceSetupNeed.confirmUnlock) return;
    await openDrawer(
      context: context,
      position: OverlayPosition.bottom,
      builder: (_) => UnlockPage(device: this),
    );
  }

  /// Opens the unlock flow for this controller.
  void openUnlockPage(BuildContext context) {
    openDrawer(
      context: context,
      position: OverlayPosition.bottom,
      builder: (_) => UnlockPage(device: this),
    );
  }

  /// The unlock status for this controller: a hairline off the unlock-mode
  /// text above it, the state as a status dot plus words, and its actions as
  /// pills. It sits inside the controller card, so it adds no box of its own.
  List<Widget> unlockWarnings(BuildContext context) {
    final lastUnlockDate = propPrefs.getZwiftClickV2LastUnlock(scanResult.deviceId, keyPrefix: unlockKeyPrefix);
    if (!isConnected || screenshotMode || trainerAppUnlocksZwiftControllers()) return [];
    if (isUnlockedForStatus && lastUnlockDate != null && isLikelyUnlocked) {
      return [
        UnlockStatusPanel(
          label:
              'Likely unlocked until ${DateFormat('EEEE, HH:mm').format(lastUnlockDate.add(const Duration(days: 1)))}',
          tone: BkStatusTone.neutral,
          actions: [_unlockAgainButton(context)],
          footer: [if (initializationTime != null) UnlockConfirm(device: this)],
        ),
      ];
    } else if (isUnlockedForStatus && lastUnlockDate != null) {
      return [
        UnlockStatusPanel(
          label: AppLocalizations.of(context).unlock_unlockedUntilAroundDate(
            DateFormat('EEEE, HH:mm').format(lastUnlockDate.add(const Duration(days: 1))),
          ),
          tone: BkStatusTone.success,
          actions: [
            _unlockAgainButton(context),
            if (kDebugMode)
              BkPillButton.secondary(
                expand: false,
                onPressed: () {
                  sendCommand(Opcode.RESET, null);
                },
                leading: const Icon(LucideIcons.rotateCcw, size: 16),
                child: const Text('Reset'),
              ),
          ],
        ),
      ];
    }
    return [
      UnlockStatusPanel(
        label: AppLocalizations.of(context).unlock_deviceIsCurrentlyLocked,
        tone: BkStatusTone.danger,
        // Riders asked what "Unlock now" does, and whether Zwift still works
        // afterwards.
        footer: [Text(AppLocalizations.of(context).unlock_lockedExplainer).xSmall.muted],
        actions: [
          Builder(
            builder: (context) {
              return BkPillButton(
                expand: false,
                onPressed: () {
                  showDropdown(
                    context: context,
                    builder: (c) => DropdownMenu(
                      children: [
                        MenuButton(
                          leading: const Icon(LucideIcons.check),
                          onPressed: (c) {
                            markUnlockedManually();
                            sendRideOn();
                          },
                          child: Text(context.i18n.unlock_markAsUnlocked),
                        ),
                        MenuDivider(),
                        MenuButton(
                          onPressed: (c) => openUnlockPage(context),
                          leading: const Icon(LucideIcons.lockOpen),
                          child: Text(AppLocalizations.of(context).unlock_unlockNow),
                        ),
                      ],
                    ),
                  );
                },
                leading: const Icon(LucideIcons.lockOpen, size: 16),
                child: Text(AppLocalizations.of(context).unlock_unlockNow),
              );
            },
          ),
        ],
      ),
    ];
  }

  Widget _unlockAgainButton(BuildContext context) {
    return BkPillButton.secondary(
      expand: false,
      onPressed: () => openUnlockPage(context),
      child: Text(AppLocalizations.of(context).unlockAgain),
    );
  }
}

/// The unlock state inside a controller card: a hairline that sets it off the
/// unlock-mode text above, the state as a [BkStatusDot], its actions as pills
/// that wrap onto a second line on a narrow card, then any footer (the
/// one-minute confirm countdown). No border and no fill of its own: the card
/// it sits in is already the surface.
class UnlockStatusPanel extends StatelessWidget {
  const UnlockStatusPanel({
    super.key,
    required this.label,
    required this.tone,
    required this.actions,
    this.footer = const [],
  });

  final String label;
  final BkStatusTone tone;
  final List<Widget> actions;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const BkGroupedDivider(indent: 0),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: BkStatusDot(label: label, tone: tone),
          ),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ...footer,
        ],
      ),
    );
  }
}
