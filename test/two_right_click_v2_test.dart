import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart' show RideButtonMask;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/training_peaks.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show RideKeyPadStatus;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickV2RightSide _puck(String id) => ZwiftClickV2RightSide(
  BleDevice(deviceId: id, name: 'Zwift Click', manufacturerDataList: const [], services: const []),
);

ControllerButton _b(ZwiftClickV2RightSide puck) => puck.availableButtons.firstWhere((b) => b.name == 'b');

Uint8List _pressing(RideButtonMask button) =>
    (RideKeyPadStatus()..buttonMap = (~button.mask) & 0xFFFFFFFF).writeToBuffer();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.connection.devices.clear();
    core.connection.debugForgetOfflineControllers();
  });
  tearDown(() {
    core.connection.devices.clear();
    core.connection.debugForgetOfflineControllers();
  });

  group('button identity', () {
    test('the first right puck keeps the plain buttons existing mappings use', () {
      final first = _puck('aa:01')..claimButtons();
      expect(first.availableButtons, contains(ZwiftButtons.b));
      expect(_puck('aa:01').availableButtons, contains(ZwiftButtons.b));
    });

    test('a second one has its own, even if built before the first connected', () {
      final first = _puck('aa:01');
      final second = _puck('aa:02');
      first.claimButtons();
      second.claimButtons();

      expect(_b(first).sourceDeviceId, isNull);
      expect(_b(second).sourceDeviceId, 'aa:02');
      expect(_b(second), isNot(_b(first)));
      // Rebuilt after a restart, switched off or not.
      expect(_b(_puck('aa:02')).sourceDeviceId, 'aa:02');
    });

    test('a press reports the puck\'s own button', () {
      _puck('aa:01').claimButtons();
      final second = _puck('aa:02')..claimButtons();
      expect(second.processClickNotification(_pressing(RideButtonMask.B_BTN)), [_b(second)]);
    });
  });

  group('mapping', () {
    late CustomApp app;
    late ZwiftClickV2RightSide first;
    late ZwiftClickV2RightSide second;

    setUp(() {
      core.settings.setTrainerApp(MyWhoosh());
      app = CustomApp(profileName: 'Mine');
      core.actionHandler.supportedApp = app;
      app.keymap.getOrCreateKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick).inGameAction =
          InGameAction.shiftDown;
      app.keymap.getOrCreateKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.longPress).inGameAction = InGameAction.uturn;
      first = _puck('aa:01')..claimButtons();
      second = _puck('aa:02')..claimButtons();
      core.connection.devices.addAll([first, second]);
      app.keymap.addNewButtons(second.availableButtons);
    });

    InGameAction? action(Keymap keymap, ZwiftClickV2RightSide puck, ButtonTrigger trigger) =>
        keymap.getKeyPair(_b(puck), trigger: trigger)?.inGameAction;

    test('the second starts with the first one\'s mapping, every trigger', () {
      expect(action(app.keymap, second, ButtonTrigger.singleClick), InGameAction.shiftDown);
      expect(action(app.keymap, second, ButtonTrigger.longPress), InGameAction.uturn);
    });

    test('changing the second leaves the first alone, across a reload', () async {
      app.keymap.getOrCreateKeyPair(_b(second), trigger: ButtonTrigger.singleClick).inGameAction =
          InGameAction.steerLeft;
      await core.settings.setKeyMap(app);

      final reloaded = CustomApp(profileName: 'Mine')..decodeKeymap(app.encodeKeymap());
      reloaded.keymap.addNewButtons([...first.availableButtons, ...second.availableButtons]);
      expect(action(reloaded.keymap, first, ButtonTrigger.singleClick), InGameAction.shiftDown);
      expect(action(reloaded.keymap, second, ButtonTrigger.singleClick), InGameAction.steerLeft);
    });

    test('restoring defaults gives the second the app\'s keys for these buttons', () {
      final template = TrainingPeaks();
      app.keymap.resetForDevice(second, template: template);
      final expected = template.keymap.getKeyPair(ZwiftButtons.b)!;
      final restored = app.keymap.getKeyPair(_b(second))!;
      expect(restored.physicalKey, expected.physicalKey);
      expect(restored.inGameAction, expected.inGameAction);
      expect(action(app.keymap, first, ButtonTrigger.singleClick), InGameAction.shiftDown);
    });

    test('right-side-only sets up every known right puck', () {
      app.keymap.getOrCreateKeyPair(_b(second), trigger: ButtonTrigger.singleClick).inGameAction = null;
      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();
      expect(action(app.keymap, second, ButtonTrigger.singleClick), InGameAction.shiftDown);
    });
  });

  test('a given name labels the controller and its buttons, and can be cleared', () async {
    final first = _puck('aa:01')..claimButtons();
    final second = _puck('aa:02')..claimButtons();
    core.connection.debugRememberController(first);
    core.connection.debugRememberController(second);

    await core.settings.setDeviceName('aa:02', '  ZCV2-B ');
    expect(second.shownName, 'ZCV2-B');
    expect(_b(second).displayName, 'B (ZCV2-B)');
    // Logs and the ignored list keep the stable name.
    expect(second.toString(), 'Zwift Click V2 (right)');
    expect(first.shownName, 'Zwift Click V2 (right)');

    await core.settings.setDeviceName('aa:02', ' ');
    expect(second.shownName, 'Zwift Click V2 (right)');
  });
}
