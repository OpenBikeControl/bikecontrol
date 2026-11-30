import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart' show TrainerMode;

/// What the iOS Live Activity and PiP get about Zone mode.
void main() {
  TrainerOverlayState state(ZoneModeStatus zone) => TrainerOverlayState(
    gear: 12,
    maxGear: 24,
    gearRatio: 2.4,
    mode: TrainerMode.ergMode,
    powerW: 132,
    cadenceRpm: 88,
    ergTargetW: 150,
    fields: const {},
    zone: zone,
  );

  test('while Zone mode holds a limit: phase, edge, time left and the labels', () {
    final m = overlayStateToActivityMap(
      state(const ZoneModeStatus.enforcing(edge: ZoneEdge.floor, targetW: 150, remaining: Duration(seconds: 24))),
      zoneLabel: 'ZONA',
      zoneBackLabel: 'Volver a SIM',
    );
    expect(m['zonePhase'], 'enforcing');
    expect(m['zoneEdge'], 'floor');
    expect(m['zoneRemainingS'], 24);
    expect(m['zoneLabel'], 'ZONA');
    expect(m['zoneBackLabel'], 'Volver a SIM');
  });

  test('off still sends every key, so nothing stale survives an update', () {
    final m = overlayStateToActivityMap(state(const ZoneModeStatus.off()));
    expect(m['zonePhase'], 'off');
    expect(m['zoneEdge'], '');
    expect(m['zoneRemainingS'], 0);
    expect(m.values, isNot(contains(null)), reason: 'NSUserDefaults crashes on null');
  });
}
