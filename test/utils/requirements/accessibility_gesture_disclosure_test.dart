// Google Play: the accessibility disclosure has to describe what the service
// is used for. A rider who accepted the keys-only one (trainer app on another
// device) and later switches to "This device" must see the full one, with
// touch gestures and the app in front, before any gesture is sent.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/utils/settings/settings.dart' show AccessibilityDisclosure;
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = 'dev.flutter.pigeon.accessibility.';
  late List<String> calls;
  late bool permission;

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    calls = [];
    permission = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final method in ['hasPermission', 'openPermissions']) {
      messenger.setMockMessageHandler('${plugin}Accessibility.$method', (_) async {
        calls.add(method);
        return const StandardMessageCodec().encodeMessage(<Object?>[method == 'hasPermission' ? permission : null]);
      });
    }
    debugHostPlatformOverride = TargetPlatform.android;
  });

  tearDown(() => debugHostPlatformOverride = null);

  AccessibilityRequirement localRequirement() =>
      core.permissions.getLocalControlRequirements().single as AccessibilityRequirement;

  test('keys-only consent does not cover touch control', () async {
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    expect(await AccessibilityRequirement().getStatus(), isTrue, reason: 'keys are covered');
    expect(await localRequirement().getStatus(), isFalse, reason: 'gestures need the full disclosure');

    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.full);
    expect(await localRequirement().getStatus(), isTrue);
  });

  test('riders who already used "This device" keep touch control', () async {
    core.settings.setLocalEnabled(true);
    expect(core.settings.getAccessibilityDisclosure(), AccessibilityDisclosure.full);
    expect(await localRequirement().getStatus(), isTrue);
  });

  test('the keys-only consent never overrides the full one', () async {
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.full);
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    expect(core.settings.getAccessibilityDisclosure(), AccessibilityDisclosure.full);
  });

  Future<BuildContext> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        theme: BkTheme.build(Brightness.light),
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('switching to This device shows the full disclosure, even with the service on', (tester) async {
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    final context = await pumpApp(tester);
    final requirement = localRequirement();

    final done = requirement.call(context, () {});
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.current;
    expect(find.textContaining(l10n.accessibilityDisclaimer), findsOneWidget);
    expect(find.textContaining(l10n.accessibilityReasonTouch.replaceAll('• ', '')), findsOneWidget);

    await tester.tap(find.text(l10n.allow));
    await tester.pumpAndSettle();
    await done;

    expect(core.settings.getAccessibilityDisclosure(), AccessibilityDisclosure.full);
    expect(calls, isNot(contains('openPermissions')), reason: 'the service is already on');
    expect(await requirement.getStatus(), isTrue);
  });

  testWidgets('declining the full disclosure keeps touch control off', (tester) async {
    core.settings.setAccessibilityDisclosure(AccessibilityDisclosure.keysOnly);
    final context = await pumpApp(tester);
    final requirement = localRequirement();

    final done = requirement.call(context, () {});
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppLocalizations.current.deny));
    await tester.pumpAndSettle();
    await done;

    expect(core.settings.getAccessibilityDisclosure(), AccessibilityDisclosure.keysOnly);
    expect(await requirement.getStatus(), isFalse);
    expect(core.settings.mayUseAccessibilityGestures(), isFalse);
  });
}
