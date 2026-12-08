import 'dart:async';

import 'package:flutter/foundation.dart';

/// Debug-only: plays the part of a trainer app, so the trainer and an incline
/// device (Elite Rizer, KICKR Climb) can be ridden on a real route without
/// one. The counterpart of the pedalling simulation: here the rider pedals and
/// BikeControl sends the terrain.
///
/// Once a second it writes FTMS Set Indoor Bike Simulation Parameters (0x11)
/// to the bridge's virtual trainer — the same write MyWhoosh sends — so the
/// grade takes the regular path: virtual shifting resistance on the trainer,
/// and the incline device following the app grade. Progress along the route
/// comes from the bridge's speed, so a climb takes longer than a descent, as
/// it would in a trainer app.
class TrainerSimulation {
  TrainerSimulation({
    required bool Function(List<int> ftmsControlPointWrite) write,
    required double? Function() speedKph,
    required bool Function() trainerAppConnected,
  }) : _write = write,
       _speedKph = speedKph,
       _trainerAppConnected = trainerAppConnected;

  /// Writes to the virtual trainer's FTMS Control Point; false while there is
  /// no bridged trainer to write to.
  final bool Function(List<int>) _write;
  final double? Function() _speedKph;

  /// A real trainer app owns the terrain while it is connected.
  final bool Function() _trainerAppConnected;

  final ValueNotifier<bool> isRunning = ValueNotifier(false);

  /// The grade last sent (0.01% signed), null while stopped.
  final ValueNotifier<int?> grade = ValueNotifier(null);

  /// Distance ridden on the route (it loops), in metres.
  final ValueNotifier<double> distanceM = ValueNotifier(0);

  Timer? _timer;

  /// Rolling resistance 0.004 (FTMS unit 0.0001) and drag area 0.51 kg/m
  /// (unit 0.01): a road bike on tarmac, what most trainer apps send.
  static const _crr = 40;
  static const _cw = 51;

  /// The route: (metres, grade %) points, joined by straight lines so the grade
  /// changes gradually like a real road. Warm-up, a 2.3 km climb with a 12%
  /// kicker, a fast descent, rollers, a long drag into a 15% wall, and a long
  /// descent back to the start, ~13 km in all.
  static const List<(double, double)> _route = [
    (0, 0),
    (800, 1),
    (1200, 4),
    (1600, 6),
    (2200, 7.5),
    (2500, 11),
    (2700, 12),
    (2900, 6),
    (3300, 5),
    (3500, 0),
    (3700, -6),
    (4400, -8),
    (4800, -4),
    (5200, -1),
    (5600, 2),
    (5800, 4),
    (6000, -2),
    (6200, 3),
    (6400, 5),
    (6600, -3),
    (6900, 0),
    (7400, 1),
    (8000, 3),
    (8800, 8),
    (9400, 9),
    (9700, 14),
    (9900, 15),
    (10050, 10),
    (10400, 7),
    (10700, 0),
    (10900, -7),
    (11600, -9),
    (12200, -5),
    (12700, -2),
    (13000, 0),
  ];

  static double get routeLengthM => _route.last.$1;

  /// The route's grade [metres] in (looping), in 0.01% rounded to 0.1% steps.
  static int gradeAt(double metres) {
    final d = metres % routeLengthM;
    for (var i = 1; i < _route.length; i++) {
      final (d1, g1) = _route[i];
      if (d <= d1) {
        final (d0, g0) = _route[i - 1];
        final pct = g0 + (g1 - g0) * (d - d0) / (d1 - d0);
        return (pct * 10).round() * 10;
      }
    }
    return 0;
  }

  void toggle() => isRunning.value ? stop() : start();

  void start() {
    if (isRunning.value) return;
    distanceM.value = 0;
    isRunning.value = true;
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
    final speed = _speedKph() ?? 0;
    if (speed > 0) distanceM.value += speed / 3.6;
    final g = gradeAt(distanceM.value);
    if (_send(g)) grade.value = g;
  }

  bool _send(int grade001Pct) {
    final g = grade001Pct.toUnsigned(16);
    return _write([0x11, 0, 0, g & 0xff, g >> 8, _crr, _cw]);
  }
}
