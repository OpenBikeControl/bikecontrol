// FulGaz (also Kinomap, the Wahoo app) takes no button input at all: it has
// no connection method to turn on. A rider whose SRAM levers still had a menu
// action next to shifting was told on every ride that those buttons "need a
// connection method", with a link to settings that has nothing to turn on.
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show screenshotMode;
import 'package:bike_control/utils/actions/base_actions.dart' show StubActions;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/fulgaz.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/home/your_buttons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  void selectApp(SupportedApp app) {
    core.settings.setTrainerApp(app);
    core.actionHandler = StubActions()..init(app);
  }

  setUp(() {
    // The harness turns screenshotMode on, which counts as a live connection
    // method; the rider had none.
    screenshotMode = false;
  });
  tearDown(() => screenshotMode = true);

  KeyPair menuPair(ControllerButton button) =>
      KeyPair(buttons: [button], physicalKey: null, logicalKey: null, inGameAction: InGameAction.toggleUi);

  group('an action on a button while an app that takes no button input is selected', () {
    test('does not wait for a connection method (there is none to turn on)', () {
      selectApp(FulGaz());
      final kp = menuPair(ZwiftButtons.y);
      expect(kp.waitsForConnectionMethod, isFalse);
      expect(kp.label, isNot(AppLocalizations.current.actionWaitsForConnectionMethod));
    });

    test('still waits for one in an app that has connection methods', () {
      selectApp(MyWhoosh());
      expect(core.logic.hasNoConnectionMethod, isTrue);
      expect(menuPair(ZwiftButtons.y).waitsForConnectionMethod, isTrue);
    });
  });

  final device = ZwiftRide(BleDevice(name: 'Zwift Ride', deviceId: 'fulgaz-ride'));

  Future<void> pumpCard(WidgetTester tester, String name) async {
    final keymap = Keymap(keyPairs: [menuPair(ZwiftButtons.y)]);
    await captureWidget(
      tester,
      name: name,
      width: 600,
      builder: (_) => ControllerButtonsCard(
        device: device,
        keymap: keymap,
        presses: ValueNotifier((button: null, generation: 0, trigger: null)),
        onUpdate: () {},
        onEdit: () {},
        wide: true,
      ),
    );
  }

  testWidgets('FulGaz: no "need a connection method" note and no link to connection settings', (tester) async {
    selectApp(FulGaz());
    await pumpCard(tester, 'ride_button_list_fulgaz');
    final l = AppLocalizations.current;
    expect(find.byKey(const ValueKey('ride-button-list-waits-note')), findsNothing);
    expect(find.byKey(const ValueKey('ride-button-list-open-connections')), findsNothing);
    expect(find.text(l.actionWaitsForConnectionMethod), findsNothing);
    final row = find.byKey(const ValueKey('ride-button-row-y'));
    expect(find.descendant(of: row, matching: find.text('–')), findsOneWidget);
  });

  testWidgets('MyWhoosh with no method on: the note stays', (tester) async {
    selectApp(MyWhoosh());
    await pumpCard(tester, 'ride_button_list_mywhoosh_waits');
    expect(find.byKey(const ValueKey('ride-button-list-waits-note')), findsOneWidget);
  });
}
