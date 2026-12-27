// The rider's overlay size scales the whole card — numeral, labels, −/+ and
// padding alike — and the window is the fitted size times that factor, on top
// of the system text size.
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/widgets/overlay/overlay_app.dart';
import 'package:bike_control/widgets/overlay/overlay_window_fit.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  TrainerOverlayState state() => const TrainerOverlayState(
    gear: 14,
    maxGear: 24,
    gearRatio: 3.53,
    mode: TrainerMode.simMode,
    powerW: 250,
    cadenceRpm: 90,
    ergTargetW: null,
    fields: {OverlayField.controls, OverlayField.power, OverlayField.cadence},
  );

  group('fitWindowSize', () {
    for (final scale in [0.75, 1.5, 2.5]) {
      test('× $scale is the 1.0 size times $scale', () {
        for (final textScale in [1.0, 1.3]) {
          final one = TrainerOverlayView.fitWindowSize(state: state(), textScaler: TextScaler.linear(textScale));
          final scaled = TrainerOverlayView.fitWindowSize(
            state: state(),
            textScaler: TextScaler.linear(textScale),
            scale: scale,
          );
          // Both are rounded up to whole pixels.
          expect(scaled.width, closeTo(one.width * scale, scale + 1));
          expect(scaled.height, closeTo(one.height * scale, scale + 1));
        }
      });
    }

    test('scale 1.0 is the size it always was', () {
      final plain = TrainerOverlayView.fitWindowSize(state: state(), textScaler: TextScaler.noScaling);
      final one = TrainerOverlayView.fitWindowSize(state: state(), textScaler: TextScaler.noScaling, scale: 1.0);
      expect(one, plain);
    });
  });

  /// The size [text] is drawn at on screen: font size × text scaler × every
  /// scale transform up to the root.
  double drawnSize(WidgetTester tester, Finder text) {
    final paragraph = tester.renderObject<RenderParagraph>(text);
    final scale = paragraph.getTransformTo(null).getMaxScaleOnAxis();
    return paragraph.textScaler.scale(paragraph.text.style!.fontSize!) * scale;
  }

  Widget overlay(double scale, {double textScale = 1.0}) => OverlayShadcnApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        child: Align(
          alignment: Alignment.topLeft,
          child: TrainerOverlayView(
            state: ValueNotifier(state()),
            scale: scale,
            pill: true,
            onPrimaryDecrement: () {},
            onPrimaryIncrement: () {},
          ),
        ),
      ),
    ),
  );

  testWidgets('the card, the gear and the buttons grow with the scale', (tester) async {
    tester.view.physicalSize = const Size(1600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(overlay(1.0));
    final card1 = tester.getSize(find.byType(TrainerOverlayView));
    final gear1 = drawnSize(tester, find.text('14'));
    final plus1 = tester.getSize(find.byIcon(LucideIcons.plus));

    await tester.pumpWidget(overlay(2.0));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'no overflow');
    final card2 = tester.getSize(find.byType(TrainerOverlayView));
    final gear2 = drawnSize(tester, find.text('14'));
    final plus2 = tester.getRect(find.byIcon(LucideIcons.plus)).size;

    expect(gear1, closeTo(TrainerOverlayView.gearSize, 0.01));
    expect(gear2, closeTo(2 * TrainerOverlayView.gearSize, 0.01));
    expect(card2.width, closeTo(2 * card1.width, 1));
    expect(card2.height, closeTo(2 * card1.height, 1));
    expect(plus2.width, closeTo(2 * plus1.width, 0.5));
  });

  testWidgets('the text size still applies on top of the scale', (tester) async {
    tester.view.physicalSize = const Size(1600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(overlay(1.5, textScale: 1.3));
    await tester.pump();
    expect(drawnSize(tester, find.text('14')), closeTo(TrainerOverlayView.gearSize * 1.5 * 1.3, 0.01));
  });

  testWidgets('a tap on + reaches the button at any scale', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      OverlayShadcnApp(
        home: Scaffold(
          child: Align(
            alignment: Alignment.topLeft,
            child: TrainerOverlayView(
              state: ValueNotifier(state()),
              scale: 2.0,
              pill: true,
              onPrimaryDecrement: () {},
              onPrimaryIncrement: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(LucideIcons.plus));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('OverlayWindowFit reports the scaled size, and again when the scale changes', (tester) async {
    final notifier = ValueNotifier(state());
    final sizes = <Size>[];
    Widget app(double scale) => OverlayShadcnApp(
      home: OverlayWindowFit(state: notifier, scale: scale, onSize: sizes.add, child: const SizedBox()),
    );
    await tester.pumpWidget(app(1.0));
    await tester.pump();
    await tester.pumpWidget(app(2.0));
    await tester.pump();
    expect(sizes, hasLength(2));
    expect(sizes.last.width, closeTo(sizes.first.width * 2, 3));
    expect(sizes.last.height, closeTo(sizes.first.height * 2, 3));
  });
}
