// The help assistant on every tab: a button in the phone's top bar, an item
// in the wide window's sidebar that opens the assistant as a side panel, and
// the tab on screen as the assistant's screen.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/help_assistant/help_assistant_page.dart';
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/shell_harness.dart';
import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();
  quietShellEnvironment();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
  );

  AppLocalizations l10n() => AppLocalizations.current;
  late SupabaseClient client;

  setUp(() async {
    await core.settings.prefs.setBool(HelpAssistantPage.disclaimerDismissedKey, true);
    core.helpAssistantAvailability.available.value = true;
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      // The shell's tests run without a network: no client may be created.
      httpClient: _NoHttp(),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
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

  final button = find.byKey(const ValueKey('assistant-button'));

  Future<void> selectTab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byType(ShellTabBar), matching: find.text(label)));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('phone: Ride has no assistant button; its "Stuck? Ask the assistant" card is the way in', (tester) async {
    await pumpShell(tester, const Size(390, 844));
    expect(find.descendant(of: find.byType(ShellTopBar), matching: button), findsNothing);
    await disposeShell(tester);
  });

  testWidgets('phone: the assistant button sits before Help in the top bar, on every other tab', (tester) async {
    await pumpShell(tester, const Size(390, 844));
    for (final tab in [l10n().navDevices, l10n().activity, l10n().navSettings]) {
      await selectTab(tester, tab);
      final bar = find.byType(ShellTopBar);
      expect(find.descendant(of: bar, matching: button), findsOneWidget, reason: tab);
      final help = find.descendant(of: bar, matching: find.byKey(const ValueKey('help-button')));
      expect(tester.getCenter(button).dx, lessThan(tester.getCenter(help).dx), reason: '$tab: before Help');
    }
    await disposeShell(tester);
  });

  testWidgets('phone: the button hides while the assistant is switched off', (tester) async {
    await pumpShell(tester, const Size(390, 844));
    await selectTab(tester, l10n().navDevices);
    expect(button, findsOneWidget);
    core.helpAssistantAvailability.available.value = false;
    await tester.pump();
    expect(button, findsNothing);
    await disposeShell(tester);
  });

  testWidgets('the tab on screen is the assistant\'s screen; the button opens it there', (tester) async {
    await pumpShell(tester, const Size(390, 844));
    expect(core.assistantScreens.snapshot()?.id, AssistantScreenId.ride);

    await selectTab(tester, l10n().navDevices);
    final devices = core.assistantScreens.snapshot();
    expect(devices?.id, AssistantScreenId.devices);
    expect(devices?.name, l10n().navDevices);

    await tester.tap(button);
    await tester.pumpAndSettle();
    final page = tester.widget<HelpAssistantPage>(find.byType(HelpAssistantPage));
    expect(page.entryPoint, 'screen_devices');
    expect(page.screen?.id, AssistantScreenId.devices);

    await tester.tap(find.byKey(const ValueKey('page-header-back')));
    await tester.pumpAndSettle();
    await disposeShell(tester);
    expect(core.assistantScreens.snapshot(), isNull, reason: 'the shell gone, no tab');
  });

  testWidgets('wide: Ask the assistant in the sidebar opens a side panel that follows the tab', (tester) async {
    await pumpShell(tester, const Size(1280, 800));
    final item = find.byKey(const ValueKey('assistant-sidebar-item'));
    expect(find.descendant(of: find.byType(ShellSidebar), matching: item), findsOneWidget);
    final help = find.descendant(of: find.byType(ShellSidebar), matching: find.byKey(const ValueKey('help-button')));
    expect(tester.getCenter(item).dy, lessThan(tester.getCenter(help).dy), reason: 'above Help');

    final contentWidth = tester.getSize(find.byKey(const ValueKey('shell-content'))).width;
    await tester.tap(item);
    await tester.pumpAndSettle();
    final panel = find.byKey(const ValueKey('assistant-side-panel'));
    expect(panel, findsOneWidget);
    expect(tester.getSize(panel).width, 340);
    expect(tester.getSize(find.byKey(const ValueKey('shell-content'))).width, lessThan(contentWidth));
    final chip = find.byKey(const ValueKey('help-assistant-screen-chip'));
    expect(find.descendant(of: chip, matching: find.text(l10n().navRide)), findsOneWidget);
    expect(tester.widget<HelpAssistantPage>(find.byType(HelpAssistantPage)).entryPoint, 'screen_ride');

    await tester.tap(find.descendant(of: find.byType(ShellSidebar), matching: find.text(l10n().navSettings)));
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget, reason: 'the panel stays open on another tab');
    expect(find.descendant(of: chip, matching: find.text(l10n().navSettings)), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('help-assistant-panel-close')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await disposeShell(tester);
  });

  testWidgets('wide: no sidebar item while the assistant is switched off', (tester) async {
    core.helpAssistantAvailability.available.value = false;
    await pumpShell(tester, const Size(1280, 800));
    expect(find.byKey(const ValueKey('assistant-sidebar-item')), findsNothing);
    await disposeShell(tester);
  });
}

class _NoHttp extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => throw StateError('no network in tests');
}
