// The action picker can go away while its key dialog is still open: the
// embedded picker is rebuilt under a new key when a controller press picks
// another button, and the drawer can be closed. Closing the dialog afterwards
// then ran setState on the disposed picker ("Null check operator used on a
// null value" in State.setState), and the edit was never saved.
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/desktop.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/widgets/custom_keymap_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import 'widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  late CustomApp app;

  setUp(() async {
    IAPManager.instance.setProForTesting(enabled: true);
    app = CustomApp(profileName: 'closed-under-dialog');
    core.settings.setTrainerApp(app);
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    core.actionHandler = DesktopActions()..init(app);
  });

  tearDown(() {
    IAPManager.instance.setProForTesting(enabled: false);
    core.actionHandler = StubActions();
  });

  testWidgets('closing the key dialog after the picker is gone neither throws nor drops the edit', (tester) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final keyPair = app.keymap.getOrCreateKeyPair(ZwiftButtons.y, trigger: ButtonTrigger.singleClick);
    keyPair.command = 'stale command';
    var updates = 0;
    final showPicker = ValueNotifier(true);
    addTearDown(showPicker.dispose);

    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        theme: ThemeData(colorScheme: ColorSchemes.lightSlate, radius: 0.7),
        home: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder<bool>(
            valueListenable: showPicker,
            builder: (context, show, _) => show
                ? ButtonEditPage(
                    device: ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'closed-under-dialog')),
                    keyPair: keyPair,
                    keymap: app.keymap,
                    trigger: ButtonTrigger.singleClick,
                    onUpdate: () => updates++,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text(AppLocalizations.current.simulateKeyboardShortcut));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HotKeyListenerDialog), findsOneWidget);

    // The picker goes away while the dialog stays up.
    showPicker.value = false;
    await tester.pump();
    expect(find.byType(ButtonEditPage), findsNothing);
    expect(find.byType(HotKeyListenerDialog), findsOneWidget);

    Navigator.of(tester.element(find.byType(HotKeyListenerDialog))).pop();
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    expect(updates, 1, reason: 'the edit is still saved');
    expect(keyPair.command, isNull, reason: 'the key replaces the old command');
    debugDefaultTargetPlatformOverride = null;
  });
}
