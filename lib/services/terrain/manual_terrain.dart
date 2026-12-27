import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The rider's own terrain while no trainer app is connected: a steady slope
/// and wind the trainer rides in SIM, for riding without a virtual world.
///
/// The grade goes to the bridge's virtual trainer as an app's FTMS Set Indoor
/// Bike Simulation Parameters (0x11) would set it, so virtual shifting, every
/// trainer protocol and an incline device follow it, without the bridge
/// counting it as a trainer app. The wind
/// goes through [FitnessBikeDefinition.setTerrainWindMs]: the bridge does not
/// trust wind in an app's 0x11.
///
/// Only with BikeControl itself picked as the trainer app. A connected trainer
/// app always owns the terrain: nothing is sent then, and the rider's terrain
/// comes back when the app leaves.
class ManualTerrain extends ChangeNotifier {
  ManualTerrain({
    required SharedPreferences? Function() prefs,
    required FitnessBikeDefinition? Function() definition,
    required bool Function() trainerAppConnected,
    bool Function()? bikeControlIsTarget,
    void Function(List<int> ftmsControlPointWrite)? onWrite,
  }) : _prefs = prefs,
       _definition = definition,
       _trainerAppConnected = trainerAppConnected,
       _bikeControlIsTarget = bikeControlIsTarget ?? _always,
       _onWrite = onWrite;

  static const _gradeKey = 'terrain_grade_001pct';
  static const _windKey = 'terrain_wind_kph';

  /// Slope range and step, in 0.01 %.
  static const int minGrade001Pct = -1000;
  static const int maxGrade001Pct = 2000;
  static const int gradeStep001Pct = 50;

  /// Wind range in km/h; positive is a headwind.
  static const int minWindKph = -30;
  static const int maxWindKph = 30;

  /// One-tap slopes for the terrain sheet, in 0.01 %.
  static const List<int> presetGrades001Pct = [0, 150, 300, 800];

  final SharedPreferences? Function() _prefs;
  final FitnessBikeDefinition? Function() _definition;
  final bool Function() _trainerAppConnected;
  final bool Function() _bikeControlIsTarget;

  static bool _always() => true;
  final void Function(List<int>)? _onWrite;

  int _grade = 0;
  int _wind = 0;
  bool _loaded = false;

  /// The saved values, once the settings are ready: the service may be built
  /// before they are.
  void _load() {
    if (_loaded) return;
    final p = _prefs();
    if (p == null) return;
    _loaded = true;
    _grade = _snapGrade(p.getInt(_gradeKey) ?? 0);
    _wind = (p.getInt(_windKey) ?? 0).clamp(minWindKph, maxWindKph);
  }

  int get grade001Pct {
    _load();
    return _grade;
  }

  int get windKph {
    _load();
    return _wind;
  }
  bool get isFlat => grade001Pct == 0 && windKph == 0;

  /// Whether the rider's terrain is what the trainer rides right now: only
  /// with BikeControl itself picked as the trainer app, and while no app is
  /// connected. Otherwise the terrain is the app's, and nothing is sent.
  bool get inCharge => _bikeControlIsTarget() && !_trainerAppConnected();

  /// The trainer this terrain last put a slope on; it is levelled before it
  /// is let go, so a slope never outlives the rider's choice.
  FitnessBikeDefinition? _owned;
  Timer? _timer;

  static int _snapGrade(int grade001Pct) =>
      ((grade001Pct / gradeStep001Pct).round() * gradeStep001Pct).clamp(minGrade001Pct, maxGrade001Pct);

  /// [kph] as m/s, null for still air.
  static double? windMs(int kph) => kph == 0 ? null : kph / 3.6;

  void setGrade001Pct(int grade001Pct) {
    _load();
    final snapped = _snapGrade(grade001Pct);
    if (snapped == _grade) return;
    _grade = snapped;
    unawaited(_prefs()?.setInt(_gradeKey, snapped));
    notifyListeners();
    apply();
  }

  void setWindKph(int kph) {
    _load();
    final clamped = kph.clamp(minWindKph, maxWindKph);
    if (clamped == _wind) return;
    _wind = clamped;
    unawaited(_prefs()?.setInt(_windKey, clamped));
    notifyListeners();
    apply();
  }

  /// Re-states the terrain once a second, as a trainer app does: the bridge
  /// smooths the grade, so a single write only gets part of the way there.
  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => apply());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  /// One step: the terrain to the trainer, while [inCharge].
  void apply() {
    _load();
    final definition = _definition();
    if (definition == null) {
      _owned = null;
      return;
    }
    if (!inCharge) {
      definition.setTerrainWindMs(null);
      // Another trainer app picked, but none connected yet: level what this
      // terrain sloped, or the slope stays until that app arrives. An app that
      // connects sets its own grade.
      if (_trainerAppConnected()) {
        _owned = null;
      } else {
        _level(definition);
      }
      return;
    }
    definition.setTerrainWindMs(windMs(_wind));
    if (_grade != 0) {
      _owned = definition;
      _write(definition, _grade);
      return;
    }
    _level(definition);
  }

  /// Back to flat: levels the trainer this terrain sloped, until the smoothed
  /// grade has arrived, then leaves the grade alone.
  void _level(FitnessBikeDefinition definition) {
    if (!identical(_owned, definition)) return;
    if (definition.appGrade.value == 0 && definition.simGrade.value == 0) {
      _owned = null;
      return;
    }
    _write(definition, 0);
  }

  void _write(FitnessBikeDefinition definition, int grade001Pct) {
    // Not through the app write path: this is no trainer app on the bridge.
    definition.setOwnTerrainGrade(grade001Pct);
    final g = grade001Pct.toUnsigned(16);
    // Crr and Cw 0: the bridge's defaults, as when no app has sent any.
    _onWrite?.call([0x11, 0, 0, g & 0xff, g >> 8, 0, 0]);
  }
}
