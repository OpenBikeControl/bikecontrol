// The keyboard's check key in the button-mapping name dialogs does what their
// own button does. It used to only close the keyboard, so a rider's renamed
// "Wahoo App (Copy)" kept its old name.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/utils/actions/base_actions.dart' show StubActions;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/utils/trainer_setup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    await applyTrainerAppSelection(MyWhoosh());
    await KeymapManager().duplicate(null, 'MyWhoosh', skipName: 'MyWhoosh (Copy)');
  });

  Future<void> pump(WidgetTester tester, Widget Function(BuildContext context) child) async {
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        theme: ThemeData(colorScheme: ColorSchemes.lightSlate, radius: 0.7),
        home: Scaffold(
          child: Center(child: Builder(builder: child)),
        ),
      ),
    );
  }

  Future<void> submit(WidgetTester tester, String name) async {
    await tester.enterText(find.byType(TextField), name);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  for (final viaKeyboard in [true, false]) {
    testWidgets('Rename applies from the ${viaKeyboard ? "keyboard's check key" : 'dialog button'}', (tester) async {
      await pump(
        tester,
        (context) => KeymapManager().getManageProfileDialog(context, 'MyWhoosh (Copy)', onDone: () {}),
      );
      await tester.tap(find.bySemanticsLabel(AppLocalizations.current.keymapManageLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppLocalizations.current.rename));
      await tester.pumpAndSettle();

      if (viaKeyboard) {
        await submit(tester, 'Frank');
      } else {
        await tester.enterText(find.byType(TextField), 'Frank');
        await tester.tap(find.widgetWithText(TextButton, AppLocalizations.current.rename));
        await tester.pumpAndSettle();
      }

      expect(find.byType(TextField), findsNothing);
      expect(core.actionHandler.supportedApp?.name, 'Frank');
      expect(core.settings.getCustomAppProfiles(), ['Frank']);
    });
  }

  testWidgets("the keyboard's check key creates a new profile", (tester) async {
    String? name;
    await pump(
      tester,
      (context) => Button.primary(
        onPressed: () async => name = await KeymapManager().showNewProfileDialog(context),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await submit(tester, 'Race');
    expect(name, 'Race');
  });

  testWidgets("the keyboard's check key duplicates a profile", (tester) async {
    await pump(
      tester,
      (context) => Button.primary(
        onPressed: () => KeymapManager().duplicate(context, 'MyWhoosh (Copy)'),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await submit(tester, 'Race');
    expect(core.settings.getCustomAppProfiles(), containsAll(['MyWhoosh (Copy)', 'Race']));
  });
}
