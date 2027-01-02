// Picking a "Predefined MyWhoosh action" (Click any button on screen >
// Shift Up) changed the button in memory only: the picker never reported the
// edit, so nothing saved it. On a wide screen the picker sits beside the
// button list and its edits are saved only when it reports one, so the
// mapping worked for that ride and was back to the old one after a restart.
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/desktop.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import 'widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  setUp(() async {
    IAPManager.instance.setProForTesting(enabled: true);
    core.settings.setTrainerApp(MyWhoosh());
    await core.settings.setLastTarget(Target.thisDevice);
    core.settings.setLocalEnabled(true);
    core.actionHandler = DesktopActions()..init(MyWhoosh());
  });

  tearDown(() {
    IAPManager.instance.setProForTesting(enabled: false);
    core.actionHandler = StubActions();
  });

  testWidgets('picking a predefined action reports the edit, so it is saved', (tester) async {
    if (defaultTargetPlatform != TargetPlatform.macOS) debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final keyPair = KeyPair(
      buttons: [ZwiftButtons.b],
      physicalKey: null,
      logicalKey: null,
      inGameAction: InGameAction.back,
    );
    var updates = 0;
    tester.view.physicalSize = const Size(400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
          child: ButtonEditPage(
            embedded: true,
            device: ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'predefined-ride')),
            keyPair: keyPair,
            keymap: MyWhoosh().keymap,
            trigger: ButtonTrigger.singleClick,
            onUpdate: () => updates++,
          ),
        ),
      ),
    );
    await tester.pump();

    final l10n = AppLocalizations.current;
    await tester.tap(find.text(l10n.simulateTouch));
    await tester.pump(const Duration(seconds: 1));
    final menu = find.byType(DropdownMenu);
    expect(menu, findsOneWidget);
    await tester.tap(find.descendant(of: menu, matching: find.text(InGameAction.shiftUp.title)));
    await tester.pump(const Duration(seconds: 1));

    expect(keyPair.inGameAction, InGameAction.shiftUp);
    expect(keyPair.touchPosition, isNot(Offset.zero));
    expect(updates, greaterThan(0), reason: 'an edit nobody hears of is never saved');
    debugDefaultTargetPlatformOverride = null;
  });
}
