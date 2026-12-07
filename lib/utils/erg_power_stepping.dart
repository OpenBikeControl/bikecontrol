import 'dart:math' as math;

import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// Where entering ERG takes the target from.
enum ErgStartSource {
  /// The last ERG target of this session.
  lastTarget,

  /// The power the trainer reads right now, rounded to the ERG step.
  currentPower,
}

/// What the manual ERG target is set and shown in.
enum ErgUnit {
  watts,

  /// Percent of the rider's FTP. The trainer still gets watts; without an FTP
  /// this behaves like [watts].
  ftpPercent,
}

/// The ERG target as every surface shows it: "85 %" in % FTP, else "213 W";
/// "-- W" while unknown.
String formatErgTarget(int? watts, {int? percent}) => percent != null ? '$percent %' : '${watts ?? '--'} W';

/// The ERG preferences of one definition, as seeded from its shifting config.
class _ErgPreferences {
  int stepW = ErgPowerStepping.defaultStepW;
  int stepPct = ErgPowerStepping.defaultStepPct;
  ErgUnit unit = ErgUnit.watts;
  ErgStartSource startSource = ErgPowerStepping.defaultStartSource;
}

/// Manual ERG handling shared by every control: the physical shifter buttons
/// (proxy_device), the on-screen buttons (Ride's virtual shifting card), and
/// the overlay controls (desktop/android/ios overlay controllers). One home for
/// the step size, the manual range and the start power so the controls can't
/// drift apart again (physical buttons once stepped 10 W while the screen
/// stepped 5 W).
///
/// The step and the start source come from the trainer's shifting config and
/// are attached to the definition with [setErgPreferences]; a definition that
/// was never seeded uses the defaults.
extension ErgPowerStepping on FitnessBikeDefinition {
  /// Watts added/removed per +/- press unless configured otherwise.
  static const int defaultStepW = 5;

  /// The steps a rider can pick.
  static const List<int> stepChoicesW = [1, 5, 10, 25];

  /// Percent of FTP added/removed per +/- press in [ErgUnit.ftpPercent].
  static const int defaultStepPct = 5;

  /// The percent steps a rider can pick.
  static const List<int> stepChoicesPct = [1, 2, 5, 10];

  /// The rider's FTP in watts, or null when not set. Wired to the ride
  /// preferences in `core`; null in tests unless a test sets it.
  static int? Function() ftpWatts = () => null;

  /// Like Zwift's Watt Lock: ERG locks the power the rider is riding.
  static const ErgStartSource defaultStartSource = ErgStartSource.currentPower;

  /// Where ERG starts when neither the last target nor the current power is
  /// known.
  static const int fallbackStartW = 150;

  /// Ceiling for MANUALLY set targets: the 2000 W the definition itself
  /// accepts. Strong riders lock 700-800 W, and a trainer that can't hold the
  /// target limits it to its own range.
  static const int maxManualW = 2000;

  static final Expando<_ErgPreferences> _preferences = Expando<_ErgPreferences>('ergPreferences');

  _ErgPreferences get _prefs => _preferences[this] ??= _ErgPreferences();

  /// Attaches the rider's ERG preferences to this definition. A step that is
  /// not one of [stepChoicesW] is ignored.
  void setErgPreferences({int? stepW, int? stepPct, ErgUnit? unit, ErgStartSource? startSource}) {
    if (stepW != null && stepChoicesW.contains(stepW)) _prefs.stepW = stepW;
    if (stepPct != null && stepChoicesPct.contains(stepPct)) _prefs.stepPct = stepPct;
    if (unit != null) _prefs.unit = unit;
    if (startSource != null) _prefs.startSource = startSource;
  }

  /// Watts added/removed per +/- press in watts.
  int get ergStepW => _preferences[this]?.stepW ?? defaultStepW;

  /// Percent of FTP added/removed per +/- press in percent.
  int get ergStepPct => _preferences[this]?.stepPct ?? defaultStepPct;

  /// The unit the rider chose, whether or not an FTP is set.
  ErgUnit get ergUnit => _preferences[this]?.unit ?? ErgUnit.watts;

  /// The FTP the percent math uses, or null when there is none.
  static int? get _ftp {
    final ftp = ftpWatts();
    return (ftp != null && ftp > 0) ? ftp : null;
  }

  /// Whether the target is set and shown in % FTP right now: the rider chose
  /// it and an FTP is set.
  bool get ergInPercent => ergUnit == ErgUnit.ftpPercent && _ftp != null;

  /// The current target in whole percent of FTP, or null when not in percent
  /// or the target is unknown.
  int? get ergTargetPercent {
    final target = ergTargetPower.value;
    return target == null ? null : ergPercentOf(target);
  }

  /// [watts] in whole percent of FTP, or null when not in percent.
  int? ergPercentOf(int watts) {
    final ftp = _ftp;
    if (!ergInPercent || ftp == null) return null;
    return (watts * 100 / ftp).round();
  }

  static int _wattsAt(int percent, int ftp) => (percent * ftp / 100).round();

  ErgStartSource get ergStartSource => _preferences[this]?.startSource ?? defaultStartSource;

  /// The target entering ERG starts at: the chosen [ergStartSource], else the
  /// other source, else [fallbackStartW]. A current power of 0 or unknown
  /// counts as unavailable; it is rounded to [ergStepW] and capped at
  /// [maxManualW].
  int ergStartPower() {
    final last = lastErgTarget;
    final lastTarget = (last != null && last > 0) ? last : null;
    final power = powerW.value;
    int? currentPower;
    if (power != null && power > 0) {
      final ftp = _ftp;
      final int rounded;
      if (ergInPercent && ftp != null) {
        final step = ergStepPct;
        rounded = math.min(_wattsAt((power * 100 / ftp / step).round() * step, ftp), maxManualW);
      } else {
        final step = ergStepW;
        rounded = math.min((power / step).round() * step, maxManualW);
      }
      if (rounded > 0) currentPower = rounded;
    }
    return switch (ergStartSource) {
          ErgStartSource.lastTarget => lastTarget ?? currentPower,
          ErgStartSource.currentPower => currentPower ?? lastTarget,
        } ??
        fallbackStartW;
  }

  /// Enters manual ERG at [ergStartPower] and returns that target.
  int enterManualErg() {
    final watts = ergStartPower();
    setManualErgPower(watts);
    return watts;
  }

  /// Enters (or stays in) manual ERG at [watts], capped to 0…[maxManualW],
  /// and returns the target set. For the "Set ERG target" button presets.
  int setManualErgTarget(int watts) {
    final target = watts.clamp(0, maxManualW);
    setManualErgPower(target);
    return target;
  }

  /// Enters (or stays in) manual ERG at [percent] of the FTP and returns the
  /// watts set, or null (nothing changed) when no FTP is set. For the "Set
  /// ERG target" presets saved in % FTP.
  int? setManualErgTargetPercent(int percent) {
    final ftp = _ftp;
    if (ftp == null) return null;
    return setManualErgTarget(_wattsAt(percent, ftp));
  }

  /// Steps the manual ERG target by ±[ergStepW] (in percent: to the next
  /// whole multiple of [ergStepPct] of the FTP) and returns the new target, or
  /// null when nothing was changed:
  ///
  /// - the current target is unknown (`ergTargetPower.value == null`, e.g.
  ///   hub-commanded ERG where the game owns the target and never reports it) —
  ///   stepping from a made-up baseline would slam the trainer;
  /// - the step would leave the manual range. A target ABOVE [maxManualW]
  ///   (set by the game) is never yanked down: up is a no-op there, down steps
  ///   relative like anywhere else.
  int? stepManualErgPower({required bool up}) {
    final current = ergTargetPower.value;
    if (current == null) return null;
    final ftp = _ftp;
    final int next;
    if (up) {
      if (current >= maxManualW) return null;
      final raw = (ergInPercent && ftp != null)
          ? _wattsAt(_nextPercent(current, ftp, up: true), ftp)
          : current + ergStepW;
      next = math.min(raw, maxManualW);
    } else {
      if (current <= 0) return null;
      final raw = (ergInPercent && ftp != null)
          ? _wattsAt(_nextPercent(current, ftp, up: false), ftp)
          : current - ergStepW;
      next = math.max(raw, 0);
    }
    setManualErgPower(next);
    return next;
  }

  /// The next whole multiple of [ergStepPct] above (or below) [watts] at
  /// [ftp]. Watts are whole, so a target set from a percent sits up to half
  /// a watt off it; that slack counts as on the step, so 213 W at FTP 250
  /// (85 %) steps to 90 % and 80 %, not to 85 % again.
  int _nextPercent(int watts, int ftp, {required bool up}) {
    final step = ergStepPct;
    final pct = watts * 100 / ftp;
    final slack = 50 / ftp + 1e-9;
    return up ? ((pct + slack) / step).floor() * step + step : math.max(((pct - slack) / step).ceil() * step - step, 0);
  }
}
