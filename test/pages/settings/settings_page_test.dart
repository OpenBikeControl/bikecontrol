// The Settings tab: the plan card on top (with today's virtual shifting trial
// while Pro is off on this device), Riding with, During the ride, Help &
// support and App — each row only where it applies.
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, screenshotMode;
import 'package:bike_control/pages/proxy_device_details.dart';
import 'package:bike_control/pages/settings/settings_page.dart';
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/widgets/app_version_line.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../widget_snapshot.dart';

Future<void> _pumpSettings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ShadcnApp(
      localizationsDelegates: [
        ...ShadcnLocalizations.localizationsDelegates,
        const OtherLocalizationsDelegate(),
        AppLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      theme: BkTheme.build(Brightness.dark),
      home: const Scaffold(
        child: SingleChildScrollView(padding: EdgeInsets.symmetric(horizontal: 12), child: SettingsPage()),
      ),
    ),
  );
  await tester.pump();
}

Finder _inSection(String key, Finder finder) => find.descendant(of: find.byKey(ValueKey(key)), matching: finder);

Future<void> main() async {
  await ensureSnapshotHarness();
  late AppLocalizations l;

  setUp(() {
    l = AppLocalizations.current;
    core.settings.setTrainerApp(MyWhoosh());
  });

  tearDown(() {
    core.connection.devices.clear();
    IAPManager.instance.setProForTesting(enabled: false);
    debugHostPlatformOverride = null;
  });

  group('plan card', () {
    testWidgets('on the trial: Go Pro and the licence card\'s meters — days, presses, virtual shifting', (
      tester,
    ) async {
      IAPManager.instance.setProForTesting(enabled: false);
      IAPManager.instance.isPurchased.value = false;
      addTearDown(() => IAPManager.instance.isPurchased.value = true);
      // Store renders leave the daily limit out; this is the real app.
      screenshotMode = false;
      addTearDown(() => screenshotMode = true);
      await _pumpSettings(tester);

      final plan = find.byKey(const ValueKey('settings-plan'));
      expect(find.descendant(of: plan, matching: find.text(l.currentPlan)), findsOneWidget);
      expect(find.descendant(of: plan, matching: find.text(l.goPro)), findsOneWidget);
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialDaysMeter)), findsOneWidget);
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialCommandsMeter)), findsOneWidget);
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialBridgeMeter)), findsOneWidget);
      final total = core.bridgeUsageTracker.dailyLimit.inMinutes;
      expect(
        find.descendant(of: plan, matching: find.text('/ $total ${l.chainTrialBridgeMeterSuffix}')),
        findsOneWidget,
      );
    });

    testWidgets('Base without a smart trainer: no trial meter, it only counts while a trainer runs', (tester) async {
      IAPManager.instance.setProForTesting(enabled: false);
      IAPManager.instance.isPurchased.value = true;
      addTearDown(() => IAPManager.instance.isPurchased.value = true);
      screenshotMode = false;
      addTearDown(() => screenshotMode = true);
      await _pumpSettings(tester);

      final plan = find.byKey(const ValueKey('settings-plan'));
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialBridgeMeter)), findsNothing);
    });

    testWidgets('Base with a smart trainer: the meter appears, and goes when the trainer disconnects', (tester) async {
      IAPManager.instance.setProForTesting(enabled: false);
      IAPManager.instance.isPurchased.value = true;
      addTearDown(() => IAPManager.instance.isPurchased.value = true);
      screenshotMode = false;
      addTearDown(() => screenshotMode = true);
      final trainer = ProxyDevice(BleDevice(deviceId: 'settings-meter-kickr', name: 'Wahoo KICKR'))..isConnected = true;
      core.connection.devices.add(trainer);
      await _pumpSettings(tester);

      final plan = find.byKey(const ValueKey('settings-plan'));
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialBridgeMeter)), findsOneWidget);
      // They bought Base: no trial days, no press limit.
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialDaysMeter)), findsNothing);
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialCommandsMeter)), findsNothing);

      trainer.isConnected = false;
      core.connection.signalChange(trainer);
      await tester.pump();
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialBridgeMeter)), findsNothing);
    });

    testWidgets('with Pro on this device: no meter and no Go Pro', (tester) async {
      IAPManager.instance.setProForTesting(enabled: true, registeredDevice: true);
      await _pumpSettings(tester);

      final plan = find.byKey(const ValueKey('settings-plan'));
      expect(find.descendant(of: plan, matching: find.text(l.goPro)), findsNothing);
      expect(find.descendant(of: plan, matching: find.text(l.chainTrialBridgeMeter)), findsNothing);
      expect(find.descendant(of: plan, matching: find.text(l.manageAction)), findsOneWidget);
    });
  });

  group('riding with', () {
    testWidgets('names the trainer app and opens Connection settings', (tester) async {
      await _pumpSettings(tester);

      final row = find.byKey(const ValueKey('settings-trainer-app'));
      expect(find.descendant(of: row, matching: find.text('MyWhoosh')), findsOneWidget);
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TrainerConnectionSettingsPage), findsOneWidget);
    });

    testWidgets('virtual shifting without a trainer: the row says so and leads to Devices', (tester) async {
      final shell = ShellController();
      ShellController.active = shell;
      addTearDown(() => ShellController.active = null);
      shell.select(AppSection.settings);
      await _pumpSettings(tester);

      final row = find.byKey(const ValueKey('settings-vs'));
      expect(find.descendant(of: row, matching: find.text(l.noProxyTrainerConnected)), findsOneWidget);
      await tester.tap(row);
      await tester.pump();
      expect(shell.section.value, AppSection.devices);
    });

    testWidgets('virtual shifting with a connected trainer that does not shift: off, and opens the trainer', (
      tester,
    ) async {
      final trainer = ProxyDevice(BleDevice(deviceId: 'settings-vs-kickr', name: 'Wahoo KICKR'))..isConnected = true;
      core.connection.devices.add(trainer);
      await _pumpSettings(tester);

      final row = find.byKey(const ValueKey('settings-vs'));
      expect(find.descendant(of: row, matching: find.text(l.statusOff)), findsOneWidget);
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ProxyDeviceDetailsPage), findsOneWidget);
    });

    testWidgets('one row for the trainer app and its connection, not two to the same page', (tester) async {
      await _pumpSettings(tester);

      expect(find.byKey(const ValueKey('settings-connection')), findsNothing);
      final row = find.byKey(const ValueKey('settings-trainer-app'));
      expect(find.descendant(of: row, matching: find.text(l.settingsTrainerAppConnection)), findsOneWidget);
    });
  });

  testWidgets('during the ride: sound everywhere, vibration and Quit only on a phone', (tester) async {
    debugHostPlatformOverride = TargetPlatform.macOS;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await _pumpSettings(tester);
    expect(_inSection('settings-during-ride', find.text(l.shiftFeedbackSound)), findsOneWidget);
    expect(_inSection('settings-during-ride', find.text(l.shiftFeedbackHaptics)), findsNothing);
    expect(find.byKey(const ValueKey('settings-quit')), findsNothing);

    debugHostPlatformOverride = TargetPlatform.android;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.pumpWidget(const SizedBox());
    await _pumpSettings(tester);
    expect(_inSection('settings-during-ride', find.text(l.shiftFeedbackHaptics)), findsOneWidget);
    expect(_inSection('settings-app', find.text(l.chainCloseAndQuit)), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('help & support and the app sections carry their rows', (tester) async {
    await _pumpSettings(tester);

    for (final text in [l.helpCenterTitle, l.onboardingMenuEntry, l.logs, l.networkTroubleshootingTitle]) {
      expect(_inSection('settings-help', find.text(text)), findsOneWidget, reason: text);
    }
    for (final text in [l.language, l.changelog, l.leaveAReview, l.license]) {
      expect(_inSection('settings-app', find.text(text)), findsOneWidget, reason: text);
    }
    // The blog lives in Activity → News; one home, not two.
    expect(find.text(l.blogTab), findsNothing);
  });

  testWidgets('the app section ends with the version, patch and update lane line', (tester) async {
    await _pumpSettings(tester);
    expect(_inSection('settings-app', find.byType(AppVersionLine)), findsOneWidget);
  });
}
