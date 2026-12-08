import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fit_tool/fit_tool.dart';

import 'elevation_track.dart';
import 'workout_recorder.dart' show WorkoutPause;
import 'workout_sample.dart';
import 'workout_summary.dart';

/// Encodes a completed workout to a standard FIT Activity file (.fit).
///
/// Layout mirrors the Garmin FIT cookbook recipe for Activity files:
/// FileId → Event(timer start) → Record × N, with a timer stop/start event
/// pair at each pause → Event(stop all) → Lap → Session → Activity. A
/// virtual shift is a rear gear change event (its rear_gear_num) just before
/// the first record in the new gear. With a grade from the trainer app,
/// every record carries it and the altitude climbed on it so far
/// ([ElevationTrack]), and the session its total ascent and descent.
///
/// A second power meter recorded for comparison goes into every record as
/// the developer field [comparePowerFieldName] (uint16, watts), declared
/// once after the FileId; the record's own power stays the main power.
class FitFileWriter {
  static const int _manufacturerDevelopment = 255; // development manufacturer id

  /// The developer field holding the second power meter.
  static const comparePowerFieldName = 'power2';
  static const comparePowerDeveloperIndex = 0;
  static const comparePowerFieldNumber = 0;
  static const int _fitBaseTypeUint16 = 0x84;

  /// [endedAt] defaults to start + moving time (rides from before pauses
  /// were tracked); [pauses] become timer stop/start events so platforms
  /// show moving time and elapsed time apart.
  static Uint8List encode({
    required List<WorkoutSample> samples,
    required WorkoutSummary summary,
    List<WorkoutPause> pauses = const [],
    DateTime? endedAt,
  }) {
    final startMs = summary.startedAt.toUtc().millisecondsSinceEpoch;
    final endMs =
        (endedAt ?? summary.endedAt)?.toUtc().millisecondsSinceEpoch ?? startMs + summary.activeDuration.inMilliseconds;

    final builder = FitFileBuilder(autoDefine: true);

    builder.add(
      FileIdMessage()
        ..type = FileType.activity
        ..manufacturer = _manufacturerDevelopment
        ..product = 1
        ..timeCreated = startMs
        ..serialNumber = 0,
    );

    final comparePower = samples.any((s) => s.comparePowerW != null);
    if (comparePower) {
      builder
        ..add(
          DeveloperDataIdMessage()
            ..developerDataIndex = comparePowerDeveloperIndex
            ..applicationVersion = 1,
        )
        ..add(
          FieldDescriptionMessage()
            ..developerDataIndex = comparePowerDeveloperIndex
            ..fieldDefinitionNumber = comparePowerFieldNumber
            ..fitBaseTypeId = _fitBaseTypeUint16
            ..fieldName = comparePowerFieldName
            ..units = 'watts',
        );
    }

    builder.add(
      EventMessage()
        ..timestamp = startMs
        ..event = Event.timer
        ..eventType = EventType.start,
    );

    // Timer events and records in time order: a pause's stop lands before
    // the first record after it.
    final timerEvents = <(int, EventType)>[
      for (final p in pauses) ...[
        (p.start.toUtc().millisecondsSinceEpoch, EventType.stop),
        (p.end.toUtc().millisecondsSinceEpoch, EventType.start),
      ],
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    var nextEvent = 0;
    void flushEventsUntil(int ms) {
      while (nextEvent < timerEvents.length && timerEvents[nextEvent].$1 <= ms) {
        final (at, type) = timerEvents[nextEvent++];
        builder.add(
          EventMessage()
            ..timestamp = at
            ..event = Event.timer
            ..eventType = type,
        );
      }
    }

    // FIT altitude is unsigned with a 500 m offset, so a course that drops
    // more than 500 m below its start would wrap: the lowest point is 0 m.
    final track = ElevationTrack.altitudes(samples);
    final lowest = track == null || track.isEmpty ? 0.0 : track.reduce(math.min);
    final altitudes = track == null ? null : [for (final a in track) a - lowest];
    int? gear;
    for (final (i, s) in samples.indexed) {
      final at = s.timestamp.toUtc().millisecondsSinceEpoch;
      flushEventsUntil(at);
      if (s.gear case final g? when g != gear) {
        gear = g;
        builder.add(
          EventMessage()
            ..timestamp = at
            ..event = Event.rearGearChange
            ..eventType = EventType.marker
            ..rearGearNum = g,
        );
      }
      final msg = RecordMessage(developerFields: comparePower ? [_comparePowerField(s.comparePowerW)] : null)
        ..timestamp = at;
      if (s.powerW != null) msg.power = s.powerW;
      if (s.cadenceRpm != null) msg.cadence = s.cadenceRpm;
      if (s.speedKph != null) msg.speed = s.speedKph! / 3.6; // FIT stores m/s
      if (s.heartRateBpm != null) msg.heartRate = s.heartRateBpm;
      if (s.gradePct != null) msg.grade = s.gradePct;
      if (altitudes != null) {
        msg
          ..altitude = altitudes[i]
          ..enhancedAltitude = altitudes[i];
      }
      builder.add(msg);
    }

    flushEventsUntil(endMs);
    builder.add(
      EventMessage()
        ..timestamp = endMs
        ..event = Event.timer
        ..eventType = EventType.stopAll,
    );

    // Every FIT activity file MUST contain at least one Lap message.
    final elapsedTimeSeconds = (endMs - startMs) / 1000.0;
    final timerTimeSeconds = summary.activeDuration.inSeconds.toDouble();
    builder.add(
      LapMessage()
        ..timestamp = endMs
        ..startTime = startMs
        ..totalElapsedTime = elapsedTimeSeconds
        ..totalTimerTime = timerTimeSeconds,
    );

    final climb = altitudes == null ? null : ElevationTrack.climb(altitudes);
    final avgHr = summary.avgHeartRateBpm == 0 ? null : summary.avgHeartRateBpm;
    final maxHr = summary.maxHeartRateBpm == 0 ? null : summary.maxHeartRateBpm;

    builder.add(
      SessionMessage()
        ..timestamp = endMs
        ..startTime = startMs
        ..sport = Sport.cycling
        ..subSport = SubSport.indoorCycling
        ..totalElapsedTime = elapsedTimeSeconds
        ..totalTimerTime = timerTimeSeconds
        ..totalDistance = summary.hasSpeed ? summary.distanceKm * 1000.0 : null
        ..avgPower = summary.avgPowerW
        ..maxPower = summary.maxPowerW
        ..totalWork = (summary.workKj * 1000).round()
        ..totalCalories = summary.energyKcal.round()
        ..avgCadence = summary.avgCadenceRpm
        ..maxCadence = summary.maxCadenceRpm == 0 ? null : summary.maxCadenceRpm
        ..avgSpeed = summary.hasSpeed ? summary.avgSpeedKph / 3.6 : null
        ..avgHeartRate = avgHr
        ..maxHeartRate = maxHr
        ..totalAscent = climb?.ascent.round()
        ..totalDescent = climb?.descent.round()
        ..firstLapIndex = 0
        ..numLaps = 1,
    );

    builder.add(
      ActivityMessage()
        ..timestamp = endMs
        ..totalTimerTime = timerTimeSeconds
        ..numSessions = 1
        ..type = Activity.manual
        ..event = Event.activity
        ..eventType = EventType.stop,
    );

    final fit = builder.build();
    return Uint8List.fromList(fit.toBytes());
  }

  /// On every record of a ride with a second meter, so all records share one
  /// definition; a second without a reading holds FIT's invalid value.
  static DeveloperField _comparePowerField(int? watts) {
    final field = DeveloperField(
      developerDataIndex: comparePowerDeveloperIndex,
      id: comparePowerFieldNumber,
      name: comparePowerFieldName,
      type: BaseType.UINT16,
      units: 'watts',
      size: 2,
      growable: false,
    );
    if (watts == null) {
      field.setEncodedValue(0, BaseType.UINT16.invalidRawValue);
    } else {
      field.setValue(0, watts.clamp(0, 0xFFFE), null);
    }
    return field;
  }
}
