import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Media keys get their icon when pressed, but a saved keymap doesn't store
/// icons. A reloaded mapping must still be found by the pressed button.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({'trainer_app': 'MyWhoosh'});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  });

  // As MediaKeyHandler creates it.
  HidDevice remote() => HidDevice('Bluetooth Media Remote', uniqueId: 'HID Device');

  // As MediaKeyHandler does for each press.
  ControllerButton press(HidDevice device) => device.getOrAddButton(
    'volumeUp',
    () => const ControllerButton('volumeUp', icon: LucideIcons.volume2),
  );

  CustomApp reload(CustomApp app) {
    final reloaded = CustomApp(profileName: app.profileName)..decodeKeymap(app.encodeKeymap());
    core.actionHandler.supportedApp = reloaded;
    return reloaded;
  }

  void assign(CustomApp app, ControllerButton button, InGameAction action) {
    app.keymap.getOrCreateKeyPair(button, trigger: ButtonTrigger.singleClick).inGameAction = action;
  }

  test('a media key mapped before a restart still has its action', () {
    final app = CustomApp(profileName: 'MyWhoosh (Copy)');
    core.actionHandler.supportedApp = app;
    assign(app, press(remote()), InGameAction.shiftUp);

    final restarted = reload(app);
    final pressed = press(remote());

    expect(restarted.keymap.getKeyPair(pressed)?.inGameAction, InGameAction.shiftUp);
    expect(restarted.keymap.hasAnyMappedAction(pressed), isTrue);
  });

  test('reassigning the key after a restart reaches the pressed button', () {
    final app = CustomApp(profileName: 'MyWhoosh (Copy)');
    core.actionHandler.supportedApp = app;
    press(remote());

    final restarted = reload(app);
    final device = remote();
    // The button list edits the buttons the device got from the saved keymap.
    assign(restarted, device.availableButtons.single, InGameAction.shiftUp);

    expect(restarted.keymap.getKeyPair(press(device))?.inGameAction, InGameAction.shiftUp);
  });

  test('reloading the keymap under a connected remote keeps one mapping per key', () {
    final app = CustomApp(profileName: 'MyWhoosh (Copy)');
    core.actionHandler.supportedApp = app;
    final device = remote();
    assign(app, press(device), InGameAction.shiftUp);

    final reloaded = reload(app)..keymap.addNewButtons(device.availableButtons);
    expect(reloaded.keymap.keyPairs, hasLength(1));

    // Editing it from the button list changes what the next press does.
    assign(reloaded, device.availableButtons.single, InGameAction.shiftDown);
    expect(reloaded.keymap.getKeyPair(press(device))?.inGameAction, InGameAction.shiftDown);
  });
}
