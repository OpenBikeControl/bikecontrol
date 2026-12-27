import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/composite_ble_definition.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/emulators/definitions/proxy_bike_definition.dart';

import '../sensors/sensor_quantity.dart';

/// Bundles the four `ValueListenable`s that drive workout recording, regardless
/// of whether the source is an FTMS passthrough (`FitnessBikeDefinition`) or a
/// Zwift-protocol-only trainer (`ProxyBikeDefinition`).
class TrainerMetrics {
  final ValueListenable<int?> powerW;
  final ValueListenable<int?> cadenceRpm;
  final ValueListenable<double?> speedKph;
  final ValueListenable<int?> heartRateBpm;

  /// Whether [heartRateBpm] currently comes from Apple Health (the sensor hub
  /// overrides the trainer's own value). Null means "never".
  final bool Function()? isHeartRateFromHealth;

  /// The virtual rear gear, where BikeControl shifts (FTMS bridge). Null for
  /// sources without gears; a ride then has no gear-change count.
  final ValueListenable<int>? gear;

  /// The virtual front chainring, counted as a shift when it flips.
  final ValueListenable<Object?>? frontRing;

  /// The grade the trainer app has the trainer on, in %, or null when it
  /// sends none (ERG). Null for sources BikeControl doesn't simulate for.
  final double? Function()? gradePct;

  /// Rider plus bike, in kg, when known. Speed is then worked out from
  /// power, grade and this weight instead of taken from the source.
  final double Function()? massKg;

  /// What the rider sees as the source (the trainer's or sensor's name).
  final String? sourceName;

  /// A second sensor's reading per quantity, recorded beside the main one
  /// for comparison, and its name; null without one. Read once per sample,
  /// so a sensor that connects mid-ride is picked up without rebinding.
  final int? Function(SensorQuantity quantity)? compareValue;
  final String? Function(SensorQuantity quantity)? compareName;

  /// The main source's name per quantity when a sensor rather than the
  /// trainer gives it; null on the trainer's own reading.
  final String? Function(SensorQuantity quantity)? mainName;

  const TrainerMetrics({
    required this.powerW,
    required this.cadenceRpm,
    required this.speedKph,
    required this.heartRateBpm,
    this.isHeartRateFromHealth,
    this.gear,
    this.frontRing,
    this.gradePct,
    this.massKg,
    this.sourceName,
    this.compareValue,
    this.compareName,
    this.mainName,
  });

  TrainerMetrics named(String? name) => _copy(sourceName: name);

  /// These metrics with second sensors to compare with.
  TrainerMetrics withCompare({
    required int? Function(SensorQuantity quantity) value,
    required String? Function(SensorQuantity quantity) name,
    String? Function(SensorQuantity quantity)? mainName,
  }) => _copy(compareValue: value, compareName: name, mainName: mainName);

  TrainerMetrics _copy({
    String? sourceName,
    int? Function(SensorQuantity quantity)? compareValue,
    String? Function(SensorQuantity quantity)? compareName,
    String? Function(SensorQuantity quantity)? mainName,
  }) => TrainerMetrics(
    powerW: powerW,
    cadenceRpm: cadenceRpm,
    speedKph: speedKph,
    heartRateBpm: heartRateBpm,
    isHeartRateFromHealth: isHeartRateFromHealth,
    gear: gear,
    frontRing: frontRing,
    gradePct: gradePct,
    massKg: massKg,
    sourceName: sourceName ?? this.sourceName,
    compareValue: compareValue ?? this.compareValue,
    compareName: compareName ?? this.compareName,
    mainName: mainName ?? this.mainName,
  );

  /// The trainer's own [quantity] as it reports it, before a picked sensor
  /// replaces it; null when it reports none or [definition] is no supported
  /// bike definition. A Zwift-protocol-only trainer is never replaced, so its
  /// published values are its own.
  static int? ownReading(Object? definition, SensorQuantity quantity) {
    if (definition is CompositeBleDefinition) {
      return ownReading(
        definition.firstOfType<FitnessBikeDefinition>() ?? definition.firstOfType<ProxyBikeDefinition>(),
        quantity,
      );
    }
    if (definition is FitnessBikeDefinition) {
      return switch (quantity) {
        SensorQuantity.power => definition.trainerOwnPowerW,
        SensorQuantity.cadence => definition.trainerOwnCadenceRpm,
        SensorQuantity.heartRate => definition.trainerOwnHeartRateBpm,
        SensorQuantity.speed => null,
      };
    }
    if (definition is ProxyBikeDefinition) {
      return switch (quantity) {
        SensorQuantity.power => definition.powerW.value,
        SensorQuantity.cadence => definition.cadenceRpm.value,
        SensorQuantity.heartRate => definition.heartRateBpm.value,
        SensorQuantity.speed => null,
      };
    }
    return null;
  }

  /// Returns null when [definition] is not a supported bike definition.
  ///
  /// Accepts a [CompositeBleDefinition] and extracts the first supported child,
  /// so callers can pass [DirconEmulator.activeDefinition] directly.
  static TrainerMetrics? fromDefinition(Object? definition, {bool Function()? isHeartRateFromHealth}) {
    if (definition is CompositeBleDefinition) {
      final fbd = definition.firstOfType<FitnessBikeDefinition>();
      if (fbd != null) return fromDefinition(fbd, isHeartRateFromHealth: isHeartRateFromHealth);
      final proxy = definition.firstOfType<ProxyBikeDefinition>();
      if (proxy != null) return fromDefinition(proxy, isHeartRateFromHealth: isHeartRateFromHealth);
      return null;
    }
    if (definition is FitnessBikeDefinition) {
      return TrainerMetrics(
        powerW: definition.powerW,
        cadenceRpm: definition.cadenceRpm,
        speedKph: definition.speedKph,
        heartRateBpm: definition.heartRateBpm,
        isHeartRateFromHealth: isHeartRateFromHealth,
        gear: definition.currentGear,
        frontRing: definition.frontRing,
        // In ERG the last SIM grade lingers; the course is not being ridden.
        gradePct: () => definition.trainerMode.value == TrainerMode.ergMode ? null : definition.simGrade.value / 100,
        massKg: () => definition.riderWeightKg.value + definition.bicycleWeightKg.value,
      );
    }
    if (definition is ProxyBikeDefinition) {
      return TrainerMetrics(
        powerW: definition.powerW,
        cadenceRpm: definition.cadenceRpm,
        speedKph: definition.speedKph,
        heartRateBpm: definition.heartRateBpm,
        isHeartRateFromHealth: isHeartRateFromHealth,
      );
    }
    return null;
  }
}
