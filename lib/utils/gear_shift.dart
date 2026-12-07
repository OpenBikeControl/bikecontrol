import 'package:bike_control/utils/core.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// The one path every on-screen gear shift takes: the home card, the
/// drivetrain page and the overlays.
///
/// While Zone mode holds a limit (ERG), a shift or ring change only moves the
/// gear the rider gets back at the hand-back; the trainer stays on the target.

/// Shifts [def] one gear. Returns whether a shift was made — false only at
/// the end of the bridge's range — so a caller can buzz on it.
bool shiftGear(FitnessBikeDefinition def, {required bool up, required String source}) {
  final keepErg = _zoneHolds;
  return up ? def.shiftUp(keepErg: keepErg) : def.shiftDown(keepErg: keepErg);
}

bool get _zoneHolds => core.zoneMode.status.value.enforcing;

/// Whether the virtual front derailleur is on, so the ring toggle shows.
bool showsFrontRingToggle(FitnessBikeDefinition def) => def.frontShiftEnabled;

/// Toggles the virtual chainring.
bool toggleFrontRing(FitnessBikeDefinition def) => def.toggleFrontChainring(keepErg: _zoneHolds);
