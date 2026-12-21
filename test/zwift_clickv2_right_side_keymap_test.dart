import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/panoroad.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/utils/trainer_setup.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickV2RightSide _rightSide() => ZwiftClickV2RightSide(
  BleDevice(deviceId: 'right-1337', name: 'Zwift Click', manufacturerDataList: const [], services: const []),
);

InGameAction? _action(SupportedApp? app, ControllerButton button) =>
    app?.keymap.getKeyPair(button, trigger: ButtonTrigger.singleClick)?.inGameAction;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Right-side-only keymap', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.actionHandler = StubActions();
      core.settings.prefs = await SharedPreferences.getInstance();
    });

    test('forks a built-in profile into a custom copy so the remap persists', () async {
      core.actionHandler.supportedApp = Zwift();

      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();

      // The active app is now an editable custom copy (built-in profiles are
      // read-only templates that reset on restart).
      final active = core.actionHandler.supportedApp;
      expect(active, isA<CustomApp>());
      expect(active!.name, 'Zwift (Copy)');

      // + still shifts up, B now shifts down.
      expect(_action(active, ZwiftButtons.shiftUpRight), InGameAction.shiftUp);
      expect(_action(active, ZwiftButtons.b), InGameAction.shiftDown);

      // And it survives a reload from storage (the reported bug: it didn't).
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final reloaded = core.settings.getKeyMap();
      expect(reloaded, isA<CustomApp>());
      expect(reloaded!.name, 'Zwift (Copy)');
      expect(_action(reloaded, ZwiftButtons.b), InGameAction.shiftDown);
      expect(_action(reloaded, ZwiftButtons.shiftUpRight), InGameAction.shiftUp);
    });

    test('edits the custom profile in place when one is already active', () async {
      final custom = CustomApp(profileName: 'My Profile');
      core.actionHandler.supportedApp = custom;

      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();

      // No "(Copy)" fork — the already-custom profile is edited directly.
      final active = core.actionHandler.supportedApp;
      expect(active, same(custom));
      expect(_action(active, ZwiftButtons.b), InGameAction.shiftDown);
      expect(_action(active, ZwiftButtons.shiftUpRight), InGameAction.shiftUp);
    });
    // B became a trainer-app-only action (no key), so with only the Local
    // (keyboard) method reaching MyWhoosh it failed with "MyWhoosh is not
    // connected" while + still pressed its key and shifted.
    test('B takes over the app\'s shift-down key so it works over the keyboard method', () async {
      core.actionHandler.supportedApp = MyWhoosh();

      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();

      final b = core.actionHandler.supportedApp!.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick)!;
      expect(b.inGameAction, InGameAction.shiftDown);
      expect(b.physicalKey, PhysicalKeyboardKey.keyI);
      expect(b.logicalKey, LogicalKeyboardKey.keyI);
      expect(b.isTrainerAppActionOnly, isFalse);
    });

    test('repairs a B left without a key by an earlier remap', () async {
      await core.settings.setClickV2RightSideOnly(true);
      core.actionHandler.supportedApp = MyWhoosh();
      KeymapManager().duplicateSync('MyWhoosh', 'MyWhoosh (Copy)');
      final b = core.actionHandler.supportedApp!.keymap.getOrCreateKeyPair(
        ZwiftButtons.b,
        trigger: ButtonTrigger.singleClick,
      );
      b.inGameAction = InGameAction.shiftDown;
      b.physicalKey = null;
      b.logicalKey = null;
      b.modifiers = [];

      ZwiftClickV2RightSide.repairRightSideShiftingKeymap();

      final repaired = core.actionHandler.supportedApp!.keymap.getKeyPair(
        ZwiftButtons.b,
        trigger: ButtonTrigger.singleClick,
      )!;
      expect(repaired.physicalKey, PhysicalKeyboardKey.keyI);
      expect(repaired.logicalKey, LogicalKeyboardKey.keyI);

      // And it is persisted, not just patched in memory.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final reloaded = core.settings.getKeyMap()!;
      expect(
        reloaded.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick)!.physicalKey,
        PhysicalKeyboardKey.keyI,
      );
    });

    test('repair leaves B alone when right-side-only is off', () async {
      core.actionHandler.supportedApp = MyWhoosh();
      KeymapManager().duplicateSync('MyWhoosh', 'MyWhoosh (Copy)');
      final b = core.actionHandler.supportedApp!.keymap.getOrCreateKeyPair(
        ZwiftButtons.b,
        trigger: ButtonTrigger.singleClick,
      );
      b.inGameAction = InGameAction.shiftDown;
      b.physicalKey = null;
      b.logicalKey = null;

      ZwiftClickV2RightSide.repairRightSideShiftingKeymap();

      expect(b.physicalKey, isNull);
    });
  });

  // A rider set up right-side-only on MyWhoosh, then switched BikeControl to
  // Panoroad with Panoroad's own buttons. The remap stayed behind on the
  // MyWhoosh copy, so on Panoroad + shifted up and B went back to Back:
  // no way to shift down.
  group('Right-side-only follows the trainer app', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      core.actionHandler = StubActions();
      core.settings.prefs = await SharedPreferences.getInstance();
    });

    test('switching to another app with its own buttons keeps B on shift down', () async {
      await applyTrainerAppSelection(MyWhoosh());
      await core.settings.setClickV2RightSideOnly(true);
      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();

      await applyTrainerAppSelection(Panoroad(), keymapChoice: KeymapSwitchChoice.useAppButtons);

      final active = core.actionHandler.supportedApp;
      expect(active, isA<CustomApp>());
      expect(active!.name, 'Panoroad (Copy)');
      expect(core.settings.getCustomKeymapOrigin('Panoroad (Copy)'), 'Panoroad');
      expect(_action(active, ZwiftButtons.b), InGameAction.shiftDown);
      expect(_action(active, ZwiftButtons.shiftUpRight), InGameAction.shiftUp);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(_action(core.settings.getKeyMap(), ZwiftButtons.b), InGameAction.shiftDown);
    });

    test('a built-in app already active when the right side connects gets B on shift down', () async {
      await core.settings.setClickV2RightSideOnly(true);
      core.actionHandler.init(Panoroad());

      ZwiftClickV2RightSide.followActiveApp();

      expect(core.actionHandler.supportedApp!.name, 'Panoroad (Copy)');
      expect(_action(core.actionHandler.supportedApp, ZwiftButtons.b), InGameAction.shiftDown);
    });

    test('switching back reuses the earlier copy instead of overwriting it', () async {
      await applyTrainerAppSelection(MyWhoosh());
      await core.settings.setClickV2RightSideOnly(true);
      ZwiftClickV2RightSide.configureRightSideShiftingKeymap();
      // The rider's own edit on the MyWhoosh copy.
      core.actionHandler.supportedApp!.keymap
              .getOrCreateKeyPair(ZwiftButtons.y, trigger: ButtonTrigger.singleClick)
              .inGameAction =
          InGameAction.uturn;
      await core.settings.setKeyMap(core.actionHandler.supportedApp!);

      await applyTrainerAppSelection(Panoroad(), keymapChoice: KeymapSwitchChoice.useAppButtons);
      await applyTrainerAppSelection(MyWhoosh(), keymapChoice: KeymapSwitchChoice.useAppButtons);

      final active = core.actionHandler.supportedApp;
      expect(active!.name, 'MyWhoosh (Copy)');
      expect(_action(active, ZwiftButtons.b), InGameAction.shiftDown);
      expect(_action(active, ZwiftButtons.y), InGameAction.uturn);
    });

    test('without right-side-only a built-in app keeps its own buttons', () async {
      await applyTrainerAppSelection(Panoroad());

      ZwiftClickV2RightSide.followActiveApp();

      expect(core.actionHandler.supportedApp, isA<Panoroad>());
      expect(_action(core.actionHandler.supportedApp, ZwiftButtons.b), InGameAction.back);
    });
  });
}
