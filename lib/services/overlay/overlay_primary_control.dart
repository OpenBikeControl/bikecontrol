import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/utils/gear_shift.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// The −/+ of the overlays and the Live Activity: a gear in SIM, the ERG
/// target in ERG (see ErgPowerStepping).
///
/// While Zone mode holds a limit they do nothing, as the Flutter overlay
/// and Ride show them disabled: the target is Zone mode's until it hands
/// back, and stepping it would leave the rider in their own ERG instead.
/// The Live Activity's buttons can't be disabled from here, so this is
/// where they are ignored.
void adjustOverlayPrimary(FitnessBikeDefinition def, {required bool increment, required ZoneModeController zone}) {
  if (zone.status.value.enforcing) return;
  if (def.trainerMode.value == TrainerMode.ergMode) {
    def.stepManualErgPower(up: increment);
  } else {
    shiftGear(def, up: increment, source: 'overlay');
  }
}
