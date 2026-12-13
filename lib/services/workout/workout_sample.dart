import '../sensors/sensor_quantity.dart';

/// One 1 Hz record of trainer telemetry. Fields are nullable because the
/// trainer may not report all metrics (e.g. no HR strap paired).
class WorkoutSample {
  final DateTime timestamp;
  final int? powerW;
  final int? cadenceRpm;
  final double? speedKph;
  final int? heartRateBpm;

  /// Whether [heartRateBpm] was read from Apple Health. Such samples must not
  /// be written back to Health with the ride — they are already there.
  final bool heartRateFromHealth;

  /// The virtual rear gear BikeControl had the trainer in; null without
  /// virtual shifting.
  final int? gear;

  /// The grade the trainer app had the trainer on, in %; null where it sent
  /// none (ERG, or a trainer BikeControl doesn't simulate for).
  final double? gradePct;

  /// Second sensors' readings, recorded beside [powerW], [heartRateBpm] and
  /// [cadenceRpm] to compare the two (trainer vs. pedals, strap vs. watch);
  /// null without one.
  final int? comparePowerW;
  final int? compareHeartRateBpm;
  final int? compareCadenceRpm;

  const WorkoutSample({
    required this.timestamp,
    this.powerW,
    this.cadenceRpm,
    this.speedKph,
    this.heartRateBpm,
    this.heartRateFromHealth = false,
    this.gear,
    this.gradePct,
    this.comparePowerW,
    this.compareHeartRateBpm,
    this.compareCadenceRpm,
  });

  /// The main reading of a comparable [quantity].
  int? main(SensorQuantity quantity) => switch (quantity) {
    SensorQuantity.power => powerW,
    SensorQuantity.heartRate => heartRateBpm,
    SensorQuantity.cadence => cadenceRpm,
    SensorQuantity.speed => speedKph?.round(),
  };

  /// The second sensor's reading of [quantity]; null for speed.
  int? compare(SensorQuantity quantity) => switch (quantity) {
    SensorQuantity.power => comparePowerW,
    SensorQuantity.heartRate => compareHeartRateBpm,
    SensorQuantity.cadence => compareCadenceRpm,
    SensorQuantity.speed => null,
  };
}
