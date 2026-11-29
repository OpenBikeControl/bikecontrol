// Android: Bluetooth media remotes and keyboards come in through BikeControl's
// accessibility service, for any target. The Devices tab's Other inputs show
// whether it is on and offer to turn it on.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/devices/devices_page.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/widgets/accessibility_disclosure_dialog.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  late bool permission;

  setUp(() {
    permission = false;
    core.actionHandler = StubActions();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.accessibility.Accessibility.hasPermission',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[permission]),
    );
    core.androidHidKeys.accessibilityEnabled.value = null;
  });

  tearDown(() {
    debugHostPlatformOverride = null;
    core.androidHidKeys.accessibilityEnabled.value = null;
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        theme: BkTheme.build(Brightness.light),
        home: Scaffold(child: SingleChildScrollView(child: OtherInputsSection(onUpdate: () {}))),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('with the service off the row offers to turn it on', (tester) async {
    debugHostPlatformOverride = TargetPlatform.android;
    await pump(tester);
    final l10n = AppLocalizations.current;

    expect(find.text(l10n.devicesAndroidMediaRemotes), findsOneWidget);
    expect(find.text(l10n.devicesAndroidMediaRemotesOff), findsOneWidget);
    expect(find.text(l10n.devicesAndroidMediaRemotesOn), findsNothing);

    await tester.tap(find.text(l10n.devicesAndroidMediaRemotesTurnOn));
    await tester.pumpAndSettle();
    expect(find.byType(AccessibilityDisclosureDialog), findsOneWidget, reason: 'the same flow as the requirement');
  });

  testWidgets('with the service on the row says how to add a remote, and follows changes', (tester) async {
    debugHostPlatformOverride = TargetPlatform.android;
    permission = true;
    await pump(tester);
    final l10n = AppLocalizations.current;

    expect(find.text(l10n.devicesAndroidMediaRemotesOn), findsOneWidget);
    expect(find.text(l10n.statusOn), findsOneWidget);
    expect(find.text(l10n.devicesAndroidMediaRemotesTurnOn), findsNothing);

    // Switched off in the system settings, picked up on resume.
    core.androidHidKeys.accessibilityEnabled.value = false;
    await tester.pumpAndSettle();
    expect(find.text(l10n.devicesAndroidMediaRemotesTurnOn), findsOneWidget);
  });

  testWidgets('the row is Android only', (tester) async {
    debugHostPlatformOverride = TargetPlatform.iOS;
    await pump(tester);
    expect(find.text(AppLocalizations.current.devicesAndroidMediaRemotes), findsNothing);
  });
}
