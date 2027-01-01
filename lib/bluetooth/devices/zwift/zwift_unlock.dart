import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart' show DeviceSetupNeed;
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_haptics.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/pages/unlock.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/interpreter.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:bike_control/widgets/zwift_button_status.dart';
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

enum ZwiftButtonPhase { checking, active, expiring, verifying, locked, unavailable, hidden }

/// A live connection state. Only the private controller implementation
/// interprets reports and supplies a possible cutoff time.
class ZwiftButtonState {
  const ZwiftButtonState(this.phase, {this.deadline});

  final ZwiftButtonPhase phase;
  final DateTime? deadline;

  bool get active => phase == ZwiftButtonPhase.active || phase == ZwiftButtonPhase.expiring;
  bool get needsUnlock => phase == ZwiftButtonPhase.locked || phase == ZwiftButtonPhase.hidden;
}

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

  /// Its controller's link dropped, or the controller is connecting again for
  /// a new challenge. A connection that comes back gets a new definition, so a
  /// parked one is never woken up again.
  bool parked = false;

  /// The vibration MyWhoosh plays right after its RideOn: stored pattern 0x48
  /// on both sides. Of every vibration seen written to the bridge in support
  /// bundles, this is the only one, and Zwift never sent it (support chat
  /// 8371e96c).
  static final _otherAppStartHaptic = ZwiftHaptics.pattern(0x48);

  int _rideOns = 0;
  int _otherAppStarts = 0;

  /// Whether every RideOn on this connection came from an app that is not
  /// Zwift: each was matched by MyWhoosh's start vibration. Counted, not
  /// flagged: the bridge serves several clients at once and does not say
  /// which one wrote, so a Zwift RideOn in between, in any order, leaves one
  /// RideOn unmatched.
  bool get rideOnsFromOtherApps => _rideOns > 0 && _otherAppStarts >= _rideOns;

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) {
    if (parked) return;
    if (characteristicUUID.toUpperCase() == FtmsMdnsConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID.toUpperCase()) {
      if (_isRideOn(characteristicData)) {
        _rideOns++;
      } else if (listEquals(characteristicData, _otherAppStartHaptic)) {
        _otherAppStarts++;
      }
    }
    super.onWriteRequest(characteristicUUID, characteristicData);
  }

  static bool _isRideOn(List<int> data) =>
      data.length >= ZwiftConstants.RIDE_ON.length &&
      listEquals(data.sublist(0, ZwiftConstants.RIDE_ON.length), ZwiftConstants.RIDE_ON);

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

  /// A reply has been forwarded on this connection. The UI waits for [buttonState].
  final ValueNotifier<bool> isUnlocked = ValueNotifier(false);
  final ValueNotifier<bool> alreadyUnlocked = ValueNotifier(false);
  final ValueNotifier<bool> waiting = ValueNotifier(false);

  /// When this connection was established.
  DateTime? connectionDate = DateTime.now();

  /// The Zwift service was missing on this connection. No status is available.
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

  /// Whether the controller is not started by BikeControl right now: starting
  /// it makes it send its only challenge of this connection, which has to wait
  /// until Zwift is there to answer it. Zwift starts it itself.
  bool get leavesHandshakeToZwift => _handshakeFallbackTimer != null && !isUnlocked.value;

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
    if (!isConnected || _restartingForChallenge || isUnlocked.value) return false;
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
    if (!isConnected || _restartingForChallenge) return;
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
    isUnlocked.addListener(_onUnlockReply);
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

  // The app forwarded a reply. Only the next controller report can confirm
  // button delivery. In particular, retire any pending cutoff immediately.
  void _onUnlockReply() {
    if (!isUnlocked.value) return;
    _publish(const ZwiftButtonState(ZwiftButtonPhase.verifying));

    final def = _clickDef;
    if (def == null || !ftmsEmulator.composite.children.contains(def)) return;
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
    } else {
      core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    }
    if (_shouldStartForStatus && _vendorMessage == null && !leavesHandshakeToZwift && !unlockServiceHidden) {
      _startForStatus().catchError((Object e, StackTrace s) {
        recordError(e, s, context: '$runtimeType.startForStatus');
      });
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

  /// A recent reply can guide session setup. Only [buttonState] describes
  /// the controller's current button permission.
  bool get isPersistedUnlocked {
    if (unlockServiceHidden) return false;
    final lastUnlock = propPrefs.getZwiftClickV2LastUnlock(scanResult.deviceId, keyPrefix: unlockKeyPrefix);
    if (lastUnlock == null) {
      return false;
    }
    return lastUnlock > DateTime.now().subtract(const Duration(days: 1));
  }

  final buttonState = ValueNotifier(const ZwiftButtonState(ZwiftButtonPhase.checking));
  Timer? _statusTimer;

  bool get showsButtonState =>
      isConnected && !screenshotMode && usesZwiftUnlock && (requiresZwiftUnlock || trainerAppUnlocksZwiftControllers());

  static const _defaultSilenceTimeout = Duration(seconds: 10);

  /// Covers the controller's ~30 s reply window plus ~10% clock drift observed
  /// on Click V2 hardware before the next `0xEA 0x05` report arrives.
  static const _challengeReplyTimeout = Duration(seconds: 40);

  void _publish(ZwiftButtonState state, {Duration? verifyTimeout, Duration? silenceTimeout}) {
    _statusTimer?.cancel();
    buttonState.value = state;
    if (isConnected) core.connection.signalChange(this);
    if (state.deadline case final deadline?) {
      final wait = deadline.difference(DateTime.now());
      final nextSilence = verifyTimeout ?? _defaultSilenceTimeout;
      _statusTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
        _publish(const ZwiftButtonState(ZwiftButtonPhase.verifying), silenceTimeout: nextSilence);
      });
    } else if (state.phase == ZwiftButtonPhase.checking && !_startedThisConnection) {
      // RideOn was deliberately held back for Zwift/Rouvy; silence is expected
      // until the controller is actually started.
      return;
    } else if (state.phase == ZwiftButtonPhase.checking || state.phase == ZwiftButtonPhase.verifying) {
      // Silence is inconclusive, including on firmware without reports.
      _statusTimer = Timer(silenceTimeout ?? _defaultSilenceTimeout, () {
        _publish(const ZwiftButtonState(ZwiftButtonPhase.unavailable));
      });
    }
  }

  void _applyButtonReport(ZwiftButtonReport report) {
    final phase = report.locked
        ? ZwiftButtonPhase.locked
        : report.possibleLockAt == null
        ? ZwiftButtonPhase.active
        : ZwiftButtonPhase.expiring;
    // When deadline is nextCheckAt (before the ~30 s challenge window), the
    // controller won't emit the next 0xEA 0x05 report until its check timer
    // (which runs ~9-10% slow on Click V2) plus the ~30 s reply timeout finish.
    final Duration? verifyTimeout;
    if (report.locked) {
      verifyTimeout = null;
    } else if (report.possibleLockAt != null) {
      verifyTimeout = _defaultSilenceTimeout;
    } else {
      final spanSeconds = report.nextCheckAt.difference(DateTime.now()).inSeconds.clamp(0, 7200);
      verifyTimeout = Duration(seconds: _challengeReplyTimeout.inSeconds + (spanSeconds * 0.15).ceil());
    }
    _publish(
      ZwiftButtonState(
        phase,
        deadline: report.locked ? null : report.possibleLockAt ?? report.nextCheckAt,
      ),
      verifyTimeout: verifyTimeout,
    );
    // A reply may have detached the definition before a rejection arrived.
    if (report.locked) _followBridgeMembership();
  }

  @visibleForTesting
  void debugApplyButtonReport(ZwiftButtonReport report) => _applyButtonReport(report);

  /// Called instead of failing when a controller using the Zwift unlock
  /// connects with its Zwift service hidden. Return true when handled — the
  /// connect then completes with a separate service-unavailable status.
  bool handleHiddenUnlockService() => false;

  /// Start the normal controller session so it can report button permission.
  Future<void> sendRideOn() => super.setupHandshake();

  /// Records that this connection sent RideOn so the initial `checking`
  /// timeout can begin if no status report has arrived yet.
  @protected
  void markStartedForStatus() {
    _startedThisConnection = true;
    if (buttonState.value.phase == ZwiftButtonPhase.checking) {
      _publish(buttonState.value);
    }
  }

  @override
  Future<void> setupHandshake() async {
    if (!usesZwiftUnlock) return super.setupHandshake();
    if (leavesHandshakeToZwift || _startedThisConnection || unlockServiceHidden) return;
    final hasScript = await DeviceScriptService.instance.hasCustomScript(runtimeType.toString());
    if (isPersistedUnlocked || hasScript) {
      markStartedForStatus();
      await super.setupHandshake();
      await sendCommandBuffer(Uint8List.fromList([0xFF, 0x04, 0x00]));
    } else if (_shouldStartForStatus) {
      await _startForStatus();
    }
  }

  bool get _shouldStartForStatus => _relaysUnlockThroughRouvy || (requiresZwiftUnlock && !zwiftUnlockInProgress.value);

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

  /// Start once for local status or for the Rouvy relay. Zwift starts
  /// its own sessions and must receive a fresh challenge.
  Future<void> _startForStatus() async {
    if (_startedThisConnection || !isConnected || isUnlocked.value || customService == null) return;
    if (holdsStartForRouvy()) return;
    markStartedForStatus();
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
    connectionDate = DateTime.now();
    _statusTimer?.cancel();
    buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.checking);

    final hasCustomService = services.any(
      (service) =>
          service.uuid == ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID.toLowerCase() ||
          service.uuid == ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID.toLowerCase(),
    );
    if (!hasCustomService && handleHiddenUnlockService()) {
      unlockServiceHidden = true;
      _publish(const ZwiftButtonState(ZwiftButtonPhase.hidden));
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
    // Only RideOns from another app (MyWhoosh) while an unlock page waits for
    // Zwift: reconnecting would restart the bridge and drop that app.
    def.onChallengeSpent = () => identical(_clickDef, def) && !def.rideOnsFromOtherApps && _onChallengeSpent();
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
    if (buttonState.value.phase == ZwiftButtonPhase.checking && _startedThisConnection) {
      _publish(buttonState.value);
    }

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

    // Attribute this to the physical connection before the shared bridge
    // broadcasts the same notification to its other children.
    final report = _clickDef?.observeControllerNotification(characteristic, bytes);
    if (report != null) _applyButtonReport(report);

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
      // A live challenge means the controller is actively waiting ~30 s for a
      // reply before sending its next 0xEA 0x05 status report.
      if (buttonState.value.phase == ZwiftButtonPhase.verifying ||
          buttonState.value.phase == ZwiftButtonPhase.unavailable) {
        _publish(const ZwiftButtonState(ZwiftButtonPhase.verifying), silenceTimeout: _challengeReplyTimeout);
      }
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
  Future<void> disconnect() async {
    _rouvyRestartTimer?.cancel();
    _challengeExpiryTimer?.cancel();
    _statusTimer?.cancel();
    buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.checking);
    if (_listensForUnlock) {
      isUnlocked.removeListener(_onUnlockReply);
      _listensForUnlock = false;
    }
    _clickDef?.dispose();
    core.rouvyMdnsEmulator.clearUnlockChallenge(_onRouvyUnlockReply);
    _followUnlockInProgress(false);
    _followRouvyConnection(false);
    if (!_restartingForChallenge) _endHandshakeLeftToZwift();
    // Connecting again for a new challenge: the definition keeps its place on
    // the bridge for the new connection to take over, but the service list it
    // shares with this link is cleared below while Zwift goes on writing to it.
    if (_restartingForChallenge) {
      if (_clickDef case final _ParkableClickDefinition def) def.parked = true;
    }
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
    return buttonState.value.needsUnlock ? DeviceSetupNeed.unlock : null;
  }

  @override
  Future<void> openSetup(BuildContext context) async {
    if (setupNeed != DeviceSetupNeed.unlock) return;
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

  List<Widget> unlockWarnings(BuildContext context) => [
    if (showsButtonState) ZwiftButtonStatus(device: this),
  ];
}
