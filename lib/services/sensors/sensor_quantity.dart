/// A rider metric that can come from the trainer or from an external sensor.
enum SensorQuantity { heartRate, cadence, power, speed }

/// The quantities a second sensor can be recorded for beside the main one,
/// to compare the two (trainer vs. pedal power, strap vs. watch heart rate),
/// in the order the app lists them.
const comparableQuantities = [SensorQuantity.power, SensorQuantity.heartRate, SensorQuantity.cadence];
