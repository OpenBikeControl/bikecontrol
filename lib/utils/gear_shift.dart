import 'dart:async';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// The one path every on-screen gear shift takes: the home card, the
/// drivetrain page and the overlays.
///
/// Riding the trainer app's gears ([FitnessBikeDefinition.followAppGearRatio]),
/// a shift is the app's to make: it goes on as a controller press would, and
/// the bridge follows the ratio the app then sends. Shifting the bridge here
/// instead lands for a moment until the app's next ratio undoes it. ERG keeps
/// the shift local, the way a controller press is handled there.
///
/// While Zone mode holds a limit (ERG), a shift or ring change only moves the
/// gear the rider gets back at the hand-back; the trainer stays on the target.

/// Whether the trainer app sets the gear on [def] right now.
bool followsAppGears(FitnessBikeDefinition def) =>
    (def.followAppGearRatio?.call() ?? false) && def.trainerMode.value != TrainerMode.ergMode;

/// Shifts [def] one gear, or hands the shift to the trainer app while it sets
/// the gear. Returns whether a shift was made or handed on — false only at
/// the end of the bridge's own range — so a caller can buzz on it.
bool shiftGear(FitnessBikeDefinition def, {required bool up, required String source}) {
  if (followsAppGears(def)) {
    final action = up ? InGameAction.shiftUp : InGameAction.shiftDown;
    unawaited(
      core.actionHandler.performInGameAction(action, source: source).catchError((Object e, StackTrace s) {
        recordError(e, s, context: '$source ${action.name}');
        return NotHandled('', button: null);
      }),
    );
    return true;
  }
  final keepErg = _zoneHolds;
  return up ? def.shiftUp(keepErg: keepErg) : def.shiftDown(keepErg: keepErg);
}

bool get _zoneHolds => core.zoneMode.status.value.enforcing;

/// No virtual front derailleur while the app sets the gear: the app's ratio
/// already is the whole drivetrain.
bool showsFrontRingToggle(FitnessBikeDefinition def) =>
    def.frontShiftEnabled && !(def.followAppGearRatio?.call() ?? false);

/// Toggles the virtual chainring unless the app sets the gear.
bool toggleFrontRing(FitnessBikeDefinition def) {
  if (def.followAppGearRatio?.call() ?? false) return false;
  return def.toggleFrontChainring(keepErg: _zoneHolds);
}
