import 'dart:async';

import 'package:flutter/foundation.dart';

/// Debug-only: plays the part of a trainer app, so the trainer and an incline
/// device (Elite Rizer, KICKR Climb) can be ridden on a hilly route without
/// one. The counterpart of the pedalling simulation: here the rider pedals and
/// BikeControl sends the terrain.
///
/// Once a second it writes FTMS Set Indoor Bike Simulation Parameters (0x11)
/// to the bridge's virtual trainer — the same write MyWhoosh sends — so the
/// grade takes the regular path: virtual shifting resistance on the trainer,
/// and the incline device following the app grade. The whole route takes
/// [duration]; then it levels the trainer and stops.
class TrainerSimulation {
  TrainerSimulation({
    required bool Function(List<int> ftmsControlPointWrite) write,
    required bool Function() trainerAppConnected,
  }) : _write = write,
       _trainerAppConnected = trainerAppConnected;

  /// Writes to the virtual trainer's FTMS Control Point; false while there is
  /// no bridged trainer to write to.
  final bool Function(List<int>) _write;

  /// A real trainer app owns the terrain while it is connected.
  final bool Function() _trainerAppConnected;

  final ValueNotifier<bool> isRunning = ValueNotifier(false);

  /// The grade last sent (0.01% signed), null while stopped.
  final ValueNotifier<int?> grade = ValueNotifier(null);

  /// Seconds into the route.
  final ValueNotifier<int> elapsedSeconds = ValueNotifier(0);

  Timer? _timer;

  /// Rolling resistance 0.004 (FTMS unit 0.0001) and drag area 0.51 kg/m
  /// (unit 0.01): a road bike on tarmac, what most trainer apps send.
  static const _crr = 40;
  static const _cw = 51;

  /// The route: (second, grade %) points, joined by straight lines so the
  /// grade changes by at most 1%/s — fast enough to fit in three minutes, slow
  /// enough for an incline device to keep up. A climb with a 12% top, a
  /// descent to -8%, a short roller, a 14% wall and a run-out back to flat.
  static const List<(int, double)> _route = [
    (0, 0),
    (10, 2),
    (25, 6),
    (40, 8),
    (50, 12),
    (58, 12),
    (66, 5),
    (76, 0),
    (86, -6),
    (100, -8),
    (110, -3),
    (120, 1),
    (130, 4),
    (140, 9),
    (150, 14),
    (158, 14),
    (166, 6),
    (174, -2),
    (180, 0),
  ];

  static Duration get duration => Duration(seconds: _route.last.$1);

  /// The route's grade [second]s in, in 0.01% rounded to 0.1% steps.
  static int gradeAt(int second) {
    for (var i = 1; i < _route.length; i++) {
      final (t1, g1) = _route[i];
      if (second <= t1) {
        final (t0, g0) = _route[i - 1];
        final pct = g0 + (g1 - g0) * (second - t0) / (t1 - t0);
        return (pct * 10).round() * 10;
      }
    }
    return 0;
  }

  void toggle() => isRunning.value ? stop() : start();

  void start() {
    if (isRunning.value) return;
    elapsedSeconds.value = 0;
    isRunning.value = true;
    _sendStep();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void stop() {
    if (!isRunning.value) return;
    _timer?.cancel();
    _timer = null;
    // Level the trainer, so the incline device comes back flat.
    if (!_trainerAppConnected()) _send(0);
    grade.value = null;
    isRunning.value = false;
  }

  void _tick() {
    if (_trainerAppConnected()) return;
    elapsedSeconds.value++;
    if (elapsedSeconds.value >= duration.inSeconds) {
      stop();
      return;
    }
    _sendStep();
  }

  void _sendStep() {
    if (_trainerAppConnected()) return;
    final g = gradeAt(elapsedSeconds.value);
    if (_send(g)) grade.value = g;
  }

  bool _send(int grade001Pct) {
    final g = grade001Pct.toUnsigned(16);
    return _write([0x11, 0, 0, g & 0xff, g >> 8, _crr, _cw]);
  }
}
