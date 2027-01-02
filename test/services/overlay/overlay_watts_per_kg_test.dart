// W/kg on the overlay: the power over the rider weight from the shifting
// settings, behind its own overlay field (off by default).
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

TrainerOverlayState _state({
  int? powerW = 210,
  double? wattsPerKg,
  Set<OverlayField> fields = const {OverlayField.power, OverlayField.wattsPerKg},
}) => TrainerOverlayState(
  gear: 10,
  maxGear: 24,
  gearRatio: 2.0,
  mode: TrainerMode.simMode,
  powerW: powerW,
  cadenceRpm: 90,
  ergTargetW: null,
  fields: fields,
  wattsPerKg: wattsPerKg,
);

void main() {
  group('wattsPerKgFor', () {
    test('is the power over the weight, to one decimal', () {
      expect(wattsPerKgFor(powerW: 210, riderWeightKg: 75, fields: {OverlayField.wattsPerKg}), 2.8);
      expect(wattsPerKgFor(powerW: 333, riderWeightKg: 70, fields: {OverlayField.wattsPerKg}), 4.8);
    });

    test('is null while the field is off, without power or without a weight', () {
      expect(wattsPerKgFor(powerW: 210, riderWeightKg: 75, fields: {OverlayField.power}), isNull);
      expect(wattsPerKgFor(powerW: null, riderWeightKg: 75, fields: {OverlayField.wattsPerKg}), isNull);
      expect(wattsPerKgFor(powerW: 210, riderWeightKg: 0, fields: {OverlayField.wattsPerKg}), isNull);
    });
  });

  test('survives the trip to the overlay isolate and counts for equality', () {
    final s = _state(wattsPerKg: 2.8);
    final back = TrainerOverlayState.fromJson(s.toJson());
    expect(back.wattsPerKg, 2.8);
    expect(back.fields, contains(OverlayField.wattsPerKg));
    expect(back, s);
    expect(_state(wattsPerKg: 2.9) == s, isFalse);
  });

  test('reaches the iOS Live Activity / PiP map', () {
    final m = overlayStateToActivityMap(_state(wattsPerKg: 2.8));
    expect(m['showWattsPerKg'], true);
    expect(m['wattsPerKg'], 2.8);
    // Always written: a Live Activity keeps a key it isn't given.
    final off = overlayStateToActivityMap(_state(fields: const {OverlayField.power}));
    expect(off['showWattsPerKg'], false);
    expect(off['wattsPerKg'], -1.0);
  });

  testWidgets('the overlay shows W/kg next to the watts while the field is on', (tester) async {
    await tester.pumpWidget(
      ShadcnApp(
        home: Scaffold(
          child: TrainerOverlayView(state: ValueNotifier(_state(wattsPerKg: 2.8)), onModeToggle: null),
        ),
      ),
    );
    expect(find.text('210 W'), findsOneWidget);
    expect(find.text('2.8 W/kg'), findsOneWidget);
  });

  testWidgets('no W/kg while the field is off', (tester) async {
    await tester.pumpWidget(
      ShadcnApp(
        home: Scaffold(
          child: TrainerOverlayView(
            state: ValueNotifier(_state(fields: const {OverlayField.power})),
            onModeToggle: null,
          ),
        ),
      ),
    );
    expect(find.textContaining('W/kg'), findsNothing);
  });

  testWidgets('-- while there is no power yet', (tester) async {
    await tester.pumpWidget(
      ShadcnApp(
        home: Scaffold(
          child: TrainerOverlayView(
            state: ValueNotifier(_state(powerW: null, fields: const {OverlayField.wattsPerKg})),
            onModeToggle: null,
          ),
        ),
      ),
    );
    expect(find.text('-- W/kg'), findsOneWidget);
  });
}
