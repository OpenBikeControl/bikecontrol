import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

export 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart' show ObcGearPosition;

/// An OpenBikeControl transport (BLE or network) that can tell the app
/// connected to it which virtual gear BikeControl is in.
abstract interface class GearStateSink {
  /// The app on the other end, once it sent its App Information.
  ValueListenable<AppInfo?> get connectedApp;

  /// An app is attached and a message can go out right now.
  bool get canSendGearState;

  /// Sends a ready-made button-state message (see
  /// [OpenBikeProtocolParser.encodeGearState]).
  Future<void> sendGearState(Uint8List message);
}

/// The OBC position of [currentGear]. With front shifting the flat index
/// concatenates the rings: the small ring is gears 1..[maxGear], the large
/// ring [maxGear]+1..2×[maxGear].
ObcGearPosition obcGearPosition({
  required int currentGear,
  required int maxGear,
  required bool frontShiftEnabled,
  required bool largeRing,
}) {
  if (!frontShiftEnabled) return ObcGearPosition(flat: currentGear);
  return ObcGearPosition(
    flat: largeRing ? maxGear + currentGear : currentGear,
    chainring: largeRing ? 2 : 1,
    cassette: currentGear,
  );
}

/// Reports BikeControl's virtual gear to connected OpenBikeControl apps as
/// `0x03` Gear Set (plus `0x04` / `0x05` with front shifting), so they can
/// show it — only to apps that listed those ids in their App Information.
///
/// Sent whenever [position] changes to a new gear and to an app as soon as it
/// connects. Nothing goes out while there is no gear ([position] is null):
/// the protocol has no "unknown gear" value.
class ObcGearBroadcaster {
  ObcGearBroadcaster({
    required Iterable<GearStateSink> Function() sinks,
    required ValueListenable<ObcGearPosition?> position,
  }) : _sinks = sinks,
       _position = position {
    _position.addListener(_onPosition);
    _disposers.add(() => _position.removeListener(_onPosition));
    _onPosition();
  }

  final Iterable<GearStateSink> Function() _sinks;
  final ValueListenable<ObcGearPosition?> _position;
  final List<VoidCallback> _disposers = [];

  /// The last position that went out; null while there is no gear.
  ObcGearPosition? _lastSent;

  /// An app connecting later gets the current gear at once instead of
  /// waiting for the next shift.
  void watchApps(Iterable<GearStateSink> sinks) {
    for (final sink in sinks) {
      void onApp() {
        final position = _position.value;
        if (position != null) _sendTo(sink, position);
      }

      sink.connectedApp.addListener(onApp);
      _disposers.add(() => sink.connectedApp.removeListener(onApp));
    }
  }

  void dispose() {
    for (final d in _disposers) {
      d();
    }
    _disposers.clear();
  }

  void _onPosition() {
    final position = _position.value;
    if (position == _lastSent) return;
    _lastSent = position;
    if (position == null) return;
    for (final sink in _sinks()) {
      _sendTo(sink, position);
    }
  }

  void _sendTo(GearStateSink sink, ObcGearPosition position) {
    final app = sink.connectedApp.value;
    if (app == null || !sink.canSendGearState) return;
    final message = OpenBikeProtocolParser.encodeGearState(position, app);
    if (message == null) return;
    unawaited(
      sink.sendGearState(message).catchError((Object e, StackTrace s) {
        recordError(e, s, context: 'ObcGear.send');
      }),
    );
  }
}

/// Keeps the gear readout of an app with gears of its own ([mirrorsTo],
/// TrainingPeaks Virtual) in step with BikeControl's virtual gear, by sending
/// it Shift Up / Shift Down presses.
///
/// The app never says which gear it is in, so the mirror keeps count: it knows
/// the gear its own presses put the app in, and presses until that is the gear
/// it should show — BikeControl's gear counted from [neutralGear], 0 there.
/// The app keeps its gear from one ride to the next (TrainingPeaks Virtual
/// saves it to the rider's account), so the count is kept too ([load] /
/// [save]); without it, every BikeControl restart left the two apart.
///
/// With the front derailleur on, the rear sprocket is mirrored
/// ([ObcGearPosition.cassette]), the number BikeControl's own `2×14` readout
/// shows; a front shift sends nothing.
///
/// What it cannot see: presses the app drops, e.g. while one of its menus is
/// open, and shifts the rider makes in the app itself.
class ObcShiftMirror {
  ObcShiftMirror({
    required Iterable<GearStateSink> Function() sinks,
    required ValueListenable<ObcGearPosition?> position,
    required bool Function(AppInfo app) mirrorsTo,
    required int Function() neutralGear,
    required int Function() load,
    required void Function(int gear) save,
    ValueListenable<bool>? pedalling,
    ValueListenable<bool>? paused,
    this.pressGap = const Duration(milliseconds: 80),
  }) : _sinks = sinks,
       _position = position,
       _mirrorsTo = mirrorsTo,
       _neutralGear = neutralGear,
       _load = load,
       _save = save,
       _pedalling = pedalling,
       _paused = paused {
    _changes.addListener(_onChange);
    _onChange();
  }

  /// The ends of the app's own gears: TrainingPeaks Virtual goes from −25 %
  /// to +75 % of its gear count, 25 unless the rider changed it, and drops
  /// presses past either end.
  static const int minAppGear = -6;
  static const int maxAppGear = 19;

  final Iterable<GearStateSink> Function() _sinks;
  final ValueListenable<ObcGearPosition?> _position;
  final bool Function(AppInfo app) _mirrorsTo;
  final int Function() _neutralGear;
  final int Function() _load;
  final void Function(int gear) _save;

  /// The rider is pedalling. An app takes no shifts while its menus are open,
  /// and it connects from one, so the first presses wait for this.
  final ValueListenable<bool>? _pedalling;

  /// Presses would do something else in the app now (workout difficulty in
  /// ERG), or move the resistance.
  final ValueListenable<bool>? _paused;

  late final Listenable _changes = Listenable.merge([_position, _pedalling, _paused]);

  /// Time between one press/release and the next, so an app that reads
  /// presses per frame does not merge them.
  final Duration pressGap;

  /// The App Information the rider was last seen pedalling under. A new one
  /// is a new session, back in the app's menus.
  AppInfo? _startedApp;

  final _watchedApps = <ValueListenable<AppInfo?>>{};

  /// An app can finish connecting after the first pedalling sample.
  void watchApps(Iterable<GearStateSink> sinks) {
    for (final sink in sinks) {
      if (_watchedApps.add(sink.connectedApp)) sink.connectedApp.addListener(_onChange);
    }
    _onChange();
  }

  bool _running = false;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _changes.removeListener(_onChange);
    for (final app in _watchedApps) {
      app.removeListener(_onChange);
    }
    _watchedApps.clear();
  }

  GearStateSink? _sink() =>
      _sinks().firstOrNullWhere((s) => s.connectedApp.value != null && _mirrorsTo(s.connectedApp.value!));

  void _onChange() {
    if (_disposed) return;
    if (_position.value == null) {
      // The next gear may be a rebuilt trainer's, not yet put back in the
      // gear the rider left it in: wait for its first pedalling data.
      _startedApp = null;
      return;
    }
    if (_running) return;
    _running = true;
    unawaited(_run());
  }

  /// Presses until the app shows the right gear or can take no more. Looks at
  /// the gear afresh before every press, so quick shifts there and back
  /// cancel out.
  Future<void> _run() async {
    // Let a drivetrain change finish moving both its gear and its gear count.
    await Future<void>.value();
    try {
      while (true) {
        final next = _nextPress();
        if (next == null) break;
        final (:sink, :id, :gear) = next;
        await sink.sendGearState(OpenBikeProtocolParser.encodePress(id, pressed: true));
        _save(gear);
        if (pressGap > Duration.zero) await Future<void>.delayed(pressGap);
        await sink.sendGearState(OpenBikeProtocolParser.encodePress(id, pressed: false));
        if (pressGap > Duration.zero) await Future<void>.delayed(pressGap);
      }
    } catch (e, s) {
      recordError(e, s, context: 'ObcShiftMirror.press');
    } finally {
      _running = false;
    }
  }

  ({GearStateSink sink, int id, int gear})? _nextPress() {
    final position = _position.value;
    if (_disposed || position == null || (_paused?.value ?? false)) return null;
    final sink = _sink();
    if (sink == null || !sink.canSendGearState) return null;
    final app = sink.connectedApp.value!;
    if (!identical(_startedApp, app)) {
      if (!(_pedalling?.value ?? true)) return null;
      _startedApp = app;
    }
    final target = ((position.cassette ?? position.flat) - _neutralGear()).clamp(minAppGear, maxAppGear);
    final current = _load();
    if (target == current) return null;
    final up = target > current;
    final id = up ? OpenBikeProtocolParser.SHIFT_UP_BUTTON_ID : OpenBikeProtocolParser.SHIFT_DOWN_BUTTON_ID;
    if (!app.supportedButtonIds.contains(id)) return null;
    return (sink: sink, id: id, gear: current + (up ? 1 : -1));
  }
}

/// The gear of the trainer BikeControl bridges with virtual shifting: the
/// first connected [ProxyDevice] that has a [FitnessBikeDefinition] — the one
/// shifter presses go to. Null when no bridged trainer shifts virtually.
class BridgeGearPosition extends ValueNotifier<ObcGearPosition?> {
  BridgeGearPosition({required Iterable<ProxyDevice> Function() proxies}) : _proxies = proxies, super(null);

  final Iterable<ProxyDevice> Function() _proxies;
  final Set<ProxyDevice> _watched = {};
  StreamSubscription<BaseDevice>? _sub;

  FitnessBikeDefinition? _def;
  Listenable? _defListenable;
  Listenable? _rideListenable;

  /// The gear a bridged trainer starts in, as [value] counts gears.
  int get neutralGear {
    final def = _def;
    if (def == null) return 0;
    if (def.shownTrainerOwnGear case final own?) return own.min < 0 ? 1 - own.min : (own.count / 2).ceil();
    return def.neutralGear;
  }

  /// Whether the rider is pedalling on the bridged trainer.
  final ValueNotifier<bool> pedalling = ValueNotifier<bool>(false);

  /// Whether an app with gears of its own should not be sent shifts: in ERG
  /// they change the workout's difficulty instead, and without wind its gears
  /// end up in the grade ([FitnessBikeDefinition.appSendsNoWind]).
  final ValueNotifier<bool> appShiftsPaused = ValueNotifier<bool>(false);

  /// Follows proxies connecting, disconnecting and switching VS on and off.
  void watchDevices(Stream<BaseDevice> deviceChanges) {
    _sub ??= deviceChanges.listen((device) {
      if (device is ProxyDevice) _resolve();
    });
    _resolve();
  }

  void _resolve() {
    for (final proxy in _proxies()) {
      if (_watched.add(proxy)) proxy.fitnessBikeListenable.addListener(_resolve);
    }
    final def = _proxies().where((p) => p.isConnected).map((p) => p.fitnessBike).whereNotNull().firstOrNull;
    if (!identical(def, _def)) {
      _defListenable?.removeListener(_read);
      _def = def;
      // A rebuilt trainer starts in its middle gear: between the two there is
      // no gear, so that does not read as a shift.
      value = null;
      _defListenable = def == null
          ? null
          : Listenable.merge([
              def.currentGear,
              def.frontRing,
              def.gearRatios,
              def.trainerOwnGear,
              def.trainerGearsInEffect,
            ]);
      _defListenable?.addListener(_read);
      _rideListenable?.removeListener(_readRide);
      _rideListenable = def == null
          ? null
          : Listenable.merge([def.cadenceRpm, def.powerW, def.trainerMode, def.appSendsNoWind]);
      _rideListenable?.addListener(_readRide);
      _readRide();
    }
    _read();
  }

  void _readRide() {
    final def = _def;
    appShiftsPaused.value = def != null && (def.trainerMode.value == TrainerMode.ergMode || def.appSendsNoWind.value);
    pedalling.value = def != null && ((def.cadenceRpm.value ?? 0) > 0 || (def.powerW.value ?? 0) > 0);
  }

  void _read() {
    final def = _def;
    // The trainer shifts by itself: its gear is the one the apps show.
    if (def?.shownTrainerOwnGear case final own?) {
      value = ObcGearPosition(flat: own.index, chainring: own.front, cassette: own.front == null ? null : own.index);
      return;
    }
    value = def == null
        ? null
        : obcGearPosition(
            currentGear: def.currentGear.value,
            maxGear: def.maxGear,
            frontShiftEnabled: def.frontShiftEnabled,
            largeRing: def.frontRing.value == FrontRing.large,
          );
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _defListenable?.removeListener(_read);
    _rideListenable?.removeListener(_readRide);
    for (final proxy in _watched) {
      proxy.fitnessBikeListenable.removeListener(_resolve);
    }
    pedalling.dispose();
    appShiftsPaused.dispose();
    super.dispose();
  }
}
