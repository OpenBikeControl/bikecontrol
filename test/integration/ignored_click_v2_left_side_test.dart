import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/emulation/emulated_peripherals.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/click_v2_onboarding.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/widgets/ignored_devices_dialog.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show propPrefs;
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'harness/test_env.dart';

Future<void> _pumpDialog(WidgetTester tester) => tester.pumpWidget(
  ShadcnApp(
    localizationsDelegates: [
      ...ShadcnLocalizations.localizationsDelegates,
      const OtherLocalizationsDelegate(),
      AppLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    theme: BkTheme.build(Brightness.dark),
    home: const Scaffold(child: IgnoredDevicesDialog()),
  ),
);

/// "Use the right side only" tells the rider the left side can be re-enabled
/// under Ignored devices, so removing it there has to bring it back for real.
Future<void> main() async {
  final env = await IntegrationEnv.setUp();

  core.connection.initialize();

  setUp(() async {
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    core.actionHandler = StubActions()..supportedApp = MyWhoosh();
  });

  testWidgets('removing the left Click V2 from Ignored devices connects it again', (tester) async {
    await tester.runAsync(() async {
      await core.settings.setClickV2OnboardingDone(true);
      final left = buildZwiftClickV2(sideCode: ZwiftConstants.CLICK_V2_LEFT_SIDE);
      final right = buildZwiftClickV2(sideCode: ZwiftConstants.CLICK_V2_RIGHT_SIDE);
      env.ble.addPeripheral(left);
      env.ble.addPeripheral(right);
      await core.connection.performScanning();
      await IntegrationEnv.waitFor(
        () => core.connection.devices.length == 2 && core.connection.devices.every((d) => d.isConnected),
        description: 'both sides to connect',
      );

      await ClickV2Onboarding.chooseRightSideOnly();
      await IntegrationEnv.waitFor(() => !left.isConnected, description: 'the left side to be dropped');

      await _pumpDialog(tester);
      await tester.pump();
      expect(find.text(ZwiftClickV2LeftSide.label), findsOneWidget);
      await tester.tap(find.byType(BkIconButton));

      await IntegrationEnv.waitFor(
        () => core.connection.devices.whereType<ZwiftClickV2LeftSide>().isNotEmpty,
        description: 'the left side to be listed again',
      );
      await IntegrationEnv.waitFor(() => left.isConnected, description: 'the left side to connect again');
      expect(ClickV2Onboarding.currentChoice, ClickV2UnlockChoice.bothWithLeftRestarts);
      expect(core.connection.devices.whereType<ZwiftClickV2RightSide>().single.isConnected, isTrue);

      await tester.pumpWidget(const SizedBox());
      await env.resetConnection();
    });
  });

  testWidgets('removing another device keeps right-side-only', (tester) async {
    await tester.runAsync(() async {
      await core.settings.setClickV2OnboardingDone(true);
      await core.settings.setClickV2RightSideOnly(true);
      await core.settings.addIgnoredDevice('other-controller', 'Zwift Click');

      await _pumpDialog(tester);
      await tester.pump();
      await tester.tap(find.byType(BkIconButton));
      await IntegrationEnv.waitFor(
        () => core.settings.getIgnoredDevices().isEmpty && core.connection.isScanning.value,
        description: 'the other controller to be removed',
      );

      expect(ClickV2Onboarding.currentChoice, ClickV2UnlockChoice.rightSideOnly);

      await tester.pumpWidget(const SizedBox());
      await env.resetConnection();
    });
  });
}
