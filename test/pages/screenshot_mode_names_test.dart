// The store boards hide the trainer app's name. Wherever a screen hides it,
// every label on that screen uses the same generic name — a "Trainer app"
// keymap under a "for MyWhoosh" header gave the real name away and read as a
// mismatch. Outside screenshot mode the real name shows everywhere.
import 'package:bike_control/bluetooth/devices/sram/sram_axs.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, screenshotMode, screenshotTrainerAppName;
import 'package:bike_control/pages/controller_settings.dart';
import 'package:bike_control/pages/navigation.dart';
import 'package:bike_control/pages/shell/app_shell.dart' show AppSection;
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/utils/prefs.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  final device = ZwiftClickV2(BleDevice(name: 'Zwift Click', deviceId: 'names-click'))
    ..firmwareVersion = '1.2.0'
    ..isConnected = true
    ..batteryLevel = 81;
  // No drawing for this one, so its page shows the plain button list under a
  // "for <app>" header instead of the 3D guide.
  final listedDevice = SramAxs(BleDevice(name: 'SRAM AXS', deviceId: 'names-axs'))
    ..availableButtons.add(ControllerButton('Wired switch'))
    ..isConnected = true;

  setUp(() async {
    core.connection.devices
      ..clear()
      ..add(device);
    core.settings.setTrainerApp(MyWhoosh());
    core.settings.setKeyMap(MyWhoosh());
    core.actionHandler.init(MyWhoosh());
    await core.settings.setLastTarget(Target.thisDevice);
    await core.settings.setClickV2OnboardingDone(true);
    propPrefs.setZwiftClickV2LastUnlock(device.scanResult.deviceId, DateTime.now());
  });
  tearDown(() => core.connection.devices.clear());

  Future<void> pump(WidgetTester tester, Widget page, {Size size = const Size(430, 2400)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.light),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: BkComponentThemes(child: page),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  final pages = <String, Widget Function()>{
    'controller settings': () => ControllerSettingsPage(device: device),
    'connection settings': () => const TrainerConnectionSettingsPage(),
    // The Ride tab's ready banner ("Your buttons are reaching …") and, on
    // wide layouts, the shell's trainer chip both name the app.
    'ride': () => const Navigation(),
    'devices': () => const Navigation(initialSection: AppSection.devices),
  };

  for (final MapEntry(key: name, value: page) in pages.entries) {
    testWidgets('$name: screenshot mode shows only the generic name', (tester) async {
      screenshotMode = true;
      await pump(tester, page());
      expect(find.textContaining('MyWhoosh'), findsNothing);
      expect(find.textContaining(screenshotTrainerAppName), findsWidgets);
    });
  }

  for (final (mode, name) in [(true, screenshotTrainerAppName), (false, 'MyWhoosh')]) {
    testWidgets('controller settings: the 3D guide names the app "$name"', (tester) async {
      screenshotMode = mode;
      addTearDown(() => screenshotMode = true);
      expect(Controller3DRegistry.assetFor(device), isNotNull);
      await pump(tester, ControllerSettingsPage(device: device));
      expect(find.text(name), findsOneWidget);
    });

    testWidgets('controller settings: the button list header and the keymap both name "$name"', (tester) async {
      screenshotMode = mode;
      addTearDown(() => screenshotMode = true);
      expect(Controller3DRegistry.assetFor(listedDevice), isNull);
      await pump(tester, ControllerSettingsPage(device: listedDevice));
      expect(find.text(AppLocalizations.current.mappingForApp(name)), findsOneWidget);
      expect(find.text(name), findsOneWidget);
    });
  }

  testWidgets('the generic name is in the rider\'s language', (tester) async {
    await AppLocalizations.load(const Locale('de'));
    addTearDown(() => AppLocalizations.load(const Locale('en')));
    expect(screenshotTrainerAppName, 'Trainer-App');
  });

  testWidgets('controller settings on a tablet: the button detail pane uses the generic name too', (tester) async {
    screenshotMode = true;
    // The iPad board's two-pane layout shows the selected button's detail.
    await pump(tester, ControllerSettingsPage(device: device), size: const Size(917, 688));
    expect(find.textContaining('MyWhoosh'), findsNothing);
  });
}
