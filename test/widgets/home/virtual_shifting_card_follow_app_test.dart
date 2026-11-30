// Riding the trainer app's gears (Zwift), the home card's − / + are the app's
// shifts: they go on as a controller's presses would, and the bridge follows
// the ratio the app sends back. Shifting the bridge here instead landed for a
// second until the app's next ratio undid it, and the ring toggle left the
// virtual big ring engaged under the app's ratio.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/widgets/drivetrain/drivetrain_controls.dart' show FrontRingToggle;
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../helpers/live_trainer.dart';

class _RecordingActions extends StubActions {
  final List<InGameAction> sent = [];

  @override
  Future<ActionResult> performInGameAction(InGameAction action, {String source = 'frontShiftCombo'}) async {
    sent.add(action);
    return NotHandled('', button: null);
  }
}

void main() {
  late _RecordingActions actions;
  setUp(() => core.actionHandler = actions = _RecordingActions());

  Future<void> pumpCard(WidgetTester tester, FitnessBikeDefinition definition) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [...ShadcnLocalizations.localizationsDelegates, AppLocalizations.delegate],
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: VirtualShiftingCard(definition: definition, trainerName: 'KICKR CORE'),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('following the app, − / + go to the app and the bridge gear stays', (tester) async {
    final definition = attachLiveTrainer(register: false).definition
      ..setFrontShiftEnabled(true)
      ..followAppGearRatio = () => true;
    await pumpCard(tester, definition);
    final before = definition.currentGear.value;
    await tester.tap(find.bySemanticsLabel(AppLocalizations.current.actionShiftUp));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(AppLocalizations.current.actionShiftDown));
    await tester.pump();
    expect(definition.currentGear.value, before);
    expect(actions.sent, [InGameAction.shiftUp, InGameAction.shiftDown]);
    expect(find.byType(FrontRingToggle), findsNothing);
    await settle(tester);
  });

  testWidgets('on its own gears, the card shifts the bridge and shows the ring toggle', (tester) async {
    final definition = attachLiveTrainer(register: false).definition..setFrontShiftEnabled(true);
    await pumpCard(tester, definition);
    final before = definition.currentGear.value;
    await tester.tap(find.bySemanticsLabel(AppLocalizations.current.actionShiftUp));
    await tester.pump();
    expect(definition.currentGear.value, before + 1);
    expect(actions.sent, isEmpty);
    expect(find.byType(FrontRingToggle), findsOneWidget);
    await settle(tester);
  });
}
