import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/utils/core.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';

/// [TrainerOverlayState.bikeGear] for the trainer [def] belongs to: its
/// active shifting config's "Like my bike" drivetrain, if the gears are still
/// the ones it made, and only with [OverlayField.bikeGear] in [fields].
String? overlayBikeGear(FitnessBikeDefinition def, Set<OverlayField> fields) {
  for (final device in core.connection.proxyDevices) {
    if (identical(device.fitnessBike, def)) {
      return bikeGearLabel(def, device.activeShiftingConfig.bikeDrivetrain, fields: fields);
    }
  }
  return null;
}
