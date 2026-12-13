import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/help_assistant/assistant_entry.dart';
import 'package:bike_control/pages/help_assistant/help_assistant_page.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SupabaseClient client;

  setUp(() async {
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    SharedPreferences.setMockInitialValues({HelpAssistantPage.disclaimerDismissedKey: true});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.helpAssistantAvailability.available.value = true;
    HelpAssistantPage.debugServiceFactory = (entryPoint, screen) => HelpAssistantService(
      supabase: client,
      entryPoint: entryPoint,
      screen: screen,
      contextBuilder: () async => {},
      diagnosticsBuilder: () async => '',
      onAnswered: (_) {},
    );
  });
  tearDown(() async {
    await client.dispose();
    HelpAssistantPage.debugServiceFactory = null;
    core.helpAssistantAvailability.available.value = true;
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: home,
      ),
    );
    await tester.pump();
  }

  /// A pushed page that tells the assistant it is [id].
  Widget page(AssistantScreenRegistry registry, AssistantScreenId id, {List<String> details = const []}) =>
      AssistantScreen(
        registry: registry,
        screen: (context) => AssistantScreenContext(id: id, name: 'Page ${id.wire}', details: details),
        child: Scaffold(
          headers: [BkPageHeader(title: 'Page ${id.wire}')],
          child: const BkPageColumn(child: SizedBox()),
        ),
      );

  testWidgets('a page is the screen while it is on top; popping it brings the one below back', (tester) async {
    final registry = AssistantScreenRegistry()
      ..setTab(() => const AssistantScreenContext(id: AssistantScreenId.devices, name: 'Devices'));
    await pump(tester, const Scaffold(child: SizedBox()));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    navigator.push(MaterialPageRoute<void>(builder: (_) => page(registry, AssistantScreenId.deviceDetails)));
    await tester.pumpAndSettle();
    expect(registry.snapshot()?.id, AssistantScreenId.deviceDetails);

    navigator.push(MaterialPageRoute<void>(builder: (_) => page(registry, AssistantScreenId.virtualShifting)));
    await tester.pumpAndSettle();
    expect(registry.snapshot()?.id, AssistantScreenId.virtualShifting);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(registry.snapshot()?.id, AssistantScreenId.deviceDetails);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(registry.snapshot()?.id, AssistantScreenId.devices);
  });

  testWidgets('the page header carries the assistant button, which opens the assistant on that screen', (
    tester,
  ) async {
    final registry = AssistantScreenRegistry();
    await pump(tester, page(registry, AssistantScreenId.trainerDetails, details: ['Trainer link: connected']));

    final button = find.byKey(const ValueKey('assistant-button'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();

    final assistant = tester.widget<HelpAssistantPage>(find.byType(HelpAssistantPage));
    expect(assistant.entryPoint, 'screen_trainer_details');
    expect(assistant.screen?.details, ['Trainer link: connected']);
    expect(find.text('Page trainer_details'), findsWidgets);
    expect(
      find.byKey(const ValueKey('assistant-button')),
      findsNothing,
      reason: 'the assistant page has no assistant button of its own',
    );
  });

  testWidgets('a page header outside a screen has no assistant button', (tester) async {
    await pump(
      tester,
      const Scaffold(
        headers: [BkPageHeader(title: 'Plain')],
        child: BkPageColumn(child: SizedBox()),
      ),
    );
    expect(find.byKey(const ValueKey('assistant-button')), findsNothing);
  });

  testWidgets('the button hides while the assistant is switched off', (tester) async {
    final registry = AssistantScreenRegistry();
    await pump(tester, page(registry, AssistantScreenId.networkCheck));
    expect(find.byKey(const ValueKey('assistant-button')), findsOneWidget);

    core.helpAssistantAvailability.available.value = false;
    await tester.pump();
    expect(find.byKey(const ValueKey('assistant-button')), findsNothing);
  });

  testWidgets('the button is labelled for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    final registry = AssistantScreenRegistry();
    await pump(tester, page(registry, AssistantScreenId.networkCheck));
    expect(find.bySemanticsLabel(AppLocalizations.current.helpAssistantEntryTitle), findsOneWidget);
    handle.dispose();
  });
}
