// A Bluetooth media remote or HID keyboard reaches BikeControl on Android
// through the accessibility service. That works whether the trainer app runs
// on this device (AndroidActions) or on another one (RemoteActions).
import 'package:accessibility/accessibility.dart';
import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/remote.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/main.dart' show ConnectionType, initializeActions;
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const plugin = 'dev.flutter.pigeon.accessibility.';
  const keysChannel = '${plugin}EventChannelMethods.hidKeyPressed';
  const source = 'Media Remote';

  late List<String> calls;
  // The last key list and ignored-device list the service was given.
  late List<String>? handledKeys;
  late List<String>? ignoredDevices;
  late int keyListeners;
  late int windowListeners;
  late bool permission;

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.connection.devices.clear();
    core.actionHandler = StubActions();
    calls = [];
    handledKeys = null;
    ignoredDevices = null;
    keyListeners = 0;
    windowListeners = 0;
    permission = true;

    for (final method in ['setHandledKeys', 'setIgnoredHidDevices', 'setTextInputFocused', 'hasPermission']) {
      messenger.setMockMessageHandler('${plugin}Accessibility.$method', (message) async {
        calls.add(method);
        final args = const StandardMessageCodec().decodeMessage(message) as List<Object?>?;
        if (method == 'setHandledKeys') handledKeys = (args!.single as List).cast<String>();
        if (method == 'setIgnoredHidDevices') ignoredDevices = (args!.single as List).cast<String>();
        return const StandardMessageCodec().encodeMessage(<Object?>[method == 'hasPermission' ? permission : null]);
      });
    }
    messenger.setMockMessageHandler('${plugin}EventChannelMethods.streamEvents', (message) async {
      final call = const StandardMethodCodec().decodeMethodCall(message);
      if (call.method == 'listen') windowListeners++;
      if (call.method == 'cancel') windowListeners--;
      return const StandardMethodCodec().encodeSuccessEnvelope(null);
    });
    messenger.setMockMessageHandler(keysChannel, (message) async {
      final call = const StandardMethodCodec().decodeMethodCall(message);
      if (call.method == 'listen') keyListeners++;
      if (call.method == 'cancel') keyListeners--;
      return const StandardMethodCodec().encodeSuccessEnvelope(null);
    });

    debugHostPlatformOverride = TargetPlatform.android;
    core.settings.setTrainerApp(MyWhoosh());
  });

  tearDown(() async {
    core.actionHandler.cleanup();
    await pumpEventQueue();
    expect(keyListeners, 0, reason: 'cleanup must stop listening for keys');
    debugHostPlatformOverride = null;
    core.actionHandler = StubActions();
    core.connection.devices.clear();
  });

  Future<void> sendKey(String hidKey, {required bool down}) async {
    await messenger.handlePlatformMessage(
      keysChannel,
      pigeonMethodCodec.encodeSuccessEnvelope(AKeyEvent(source: source, hidKey: hidKey, keyDown: down, keyUp: !down)),
      (_) {},
    );
    await pumpEventQueue();
  }

  test('with the trainer app on another device, a media remote shows up as a controller', () async {
    final app = CustomApp(profileName: 'Remote');
    app.setKey(
      ControllerButton('KEYCODE_MEDIA_PLAY_PAUSE'),
      physicalKey: null,
      logicalKey: null,
      inGameAction: InGameAction.shiftUp,
    );
    await core.settings.setKeyMap(app);
    await core.settings.setLastTarget(Target.otherDevice);
    expect(core.actionHandler, isA<RemoteActions>());
    await pumpEventQueue();

    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    await sendKey('KEYCODE_MEDIA_NEXT', down: false);

    final hid = core.connection.devices.whereType<HidDevice>().where((d) => d.name == source).toList();
    expect(hid, hasLength(1), reason: 'remote mode must not drop keys from the accessibility service');
    expect(hid.single.availableButtons.map((b) => b.name), contains('KEYCODE_MEDIA_NEXT'));
    expect(
      handledKeys,
      contains('KEYCODE_MEDIA_PLAY_PAUSE'),
      reason: 'the service must know which keys to take in the background',
    );
  });

  test('a key assigned after the built-in profile was copied is taken in the background', () async {
    await core.settings.setLastTarget(Target.otherDevice);
    await pumpEventQueue();
    expect(core.actionHandler.supportedApp, isNot(isA<CustomApp>()));

    // The first press on a built-in profile copies it into a custom one.
    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    await sendKey('KEYCODE_MEDIA_NEXT', down: false);
    final custom = core.actionHandler.supportedApp;
    expect(custom, isA<CustomApp>());

    final button = custom!.keymap.keyPairs.expand((p) => p.buttons).firstWhere((b) => b.name == 'KEYCODE_MEDIA_NEXT');
    custom.keymap.getOrCreateKeyPair(button, trigger: ButtonTrigger.singleClick).inGameAction = InGameAction.shiftUp;
    custom.keymap.signalUpdate();
    await pumpEventQueue();

    expect(handledKeys, contains('KEYCODE_MEDIA_NEXT'), reason: 'the service must follow the copied profile');
  });

  test('without a target, keys still register', () async {
    initializeActions(ConnectionType.unknown);
    expect(core.actionHandler, isA<StubActions>());
    await pumpEventQueue();
    expect(keyListeners, 1, reason: 'the service only hands keys over while BikeControl listens');

    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    await sendKey('KEYCODE_MEDIA_NEXT', down: false);
    expect(core.connection.devices.whereType<HidDevice>().where((d) => d.name == source), hasLength(1));
  });

  test('cleanup tells the service to stop taking keys', () async {
    final app = CustomApp(profileName: 'Remote');
    app.setKey(
      ControllerButton('KEYCODE_MEDIA_NEXT'),
      physicalKey: null,
      logicalKey: null,
      inGameAction: InGameAction.shiftUp,
    );
    await core.settings.setKeyMap(app);
    await core.settings.setLastTarget(Target.otherDevice);
    await pumpEventQueue();
    expect(handledKeys, contains('KEYCODE_MEDIA_NEXT'));

    core.actionHandler.cleanup();
    await pumpEventQueue();
    expect(handledKeys, isEmpty, reason: 'nobody listens any more, so no key may be swallowed');
  });

  test('switching targets keeps a single key subscription', () async {
    await core.settings.setLastTarget(Target.thisDevice);
    expect(core.actionHandler, isA<AndroidActions>());
    await core.settings.setLastTarget(Target.otherDevice);
    await core.settings.setLastTarget(Target.thisDevice);
    await core.settings.setLastTarget(Target.otherDevice);
    await pumpEventQueue();
    expect(keyListeners, 1);

    await sendKey('KEYCODE_VOLUME_UP', down: true);
    await sendKey('KEYCODE_VOLUME_UP', down: false);
    final hid = core.connection.devices.whereType<HidDevice>().where((d) => d.name == source).single;
    expect(hid.availableButtons.where((b) => b.name == 'KEYCODE_VOLUME_UP'), hasLength(1));
  });

  test('ignoring a HID device works with the trainer app on another device', () async {
    await core.settings.setLastTarget(Target.otherDevice);
    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    final hid = core.connection.devices.whereType<HidDevice>().single;

    hid.ignore();
    await pumpEventQueue();

    expect(ignoredDevices, [source], reason: 'only this device is left alone');
    expect(core.settings.getIgnoredDevices().map((d) => d.name), contains(source), reason: 'listed, with a way back');
    expect(core.connection.devices.whereType<HidDevice>(), isEmpty);

    // A key that still slips through (sent before the service knew) is dropped.
    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    expect(core.connection.devices.whereType<HidDevice>(), isEmpty);

    // Other remotes keep working.
    await messenger.handlePlatformMessage(
      keysChannel,
      pigeonMethodCodec.encodeSuccessEnvelope(
        AKeyEvent(source: 'Other Remote', hidKey: 'KEYCODE_MEDIA_NEXT', keyDown: true, keyUp: false),
      ),
      (_) {},
    );
    await pumpEventQueue();
    expect(core.connection.devices.whereType<HidDevice>().map((d) => d.name), ['Other Remote']);

    // Undo from the ignored devices list.
    final entry = core.settings.getIgnoredDevices().firstWhere((d) => d.name == source);
    await core.settings.removeIgnoredDevice(entry.id);
    await pumpEventQueue();
    expect(ignoredDevices, isEmpty);
  });

  test('ignored HID devices reach the service when keys are attached', () async {
    await core.settings.addIgnoredDevice(HidDevice.ignoredId(source), source);
    await core.settings.setLastTarget(Target.otherDevice);
    await pumpEventQueue();
    expect(ignoredDevices, [source]);
  });

  test('the accessibility hint follows the accessibility service, not the Local method', () async {
    await core.settings.setLastTarget(Target.otherDevice);
    final hid = HidDevice(source);
    expect(core.settings.getLocalEnabled(), isFalse);

    core.androidHidKeys.accessibilityEnabled.value = true;
    expect(hid.showsAccessibilityHint, isFalse, reason: 'the service is on, so keys come in from the background');

    core.androidHidKeys.accessibilityEnabled.value = false;
    expect(hid.showsAccessibilityHint, isTrue);

    debugHostPlatformOverride = TargetPlatform.iOS;
    expect(hid.showsAccessibilityHint, isFalse);
    debugHostPlatformOverride = TargetPlatform.android;
  });

  group('with the trainer app on another device', () {
    test('a gamepad asks for the accessibility service while it is off', () async {
      permission = false;
      await core.settings.setLastTarget(Target.otherDevice);
      await pumpEventQueue();
      final pad = GamepadDevice('Pad', id: 'pad-remote');
      expect(pad.setupNeed, DeviceSetupNeed.setup, reason: 'behind the trainer app it only works through the service');

      permission = true;
      await core.androidHidKeys.refreshAccessibilityEnabled();
      expect(pad.setupNeed, isNull);
    });

    test('a HID device asks for the accessibility service while it is off', () async {
      permission = false;
      await core.settings.setLastTarget(Target.otherDevice);
      await pumpEventQueue();
      expect(HidDevice(source).setupNeed, DeviceSetupNeed.setup);
    });

    test('the accessibility requirement reports the service', () async {
      await core.settings.setLastTarget(Target.otherDevice);
      expect(await AccessibilityRequirement().getStatus(), isTrue);
      permission = false;
      expect(await AccessibilityRequirement().getStatus(), isFalse);
    });
  });

  test('a target change cleans up the handler it replaces, and keys keep coming', () async {
    await core.settings.setLastTarget(Target.thisDevice);
    await pumpEventQueue();
    expect(windowListeners, 1);

    await core.settings.setLastTarget(Target.otherDevice);
    await pumpEventQueue();
    expect(windowListeners, 0, reason: 'the old AndroidActions must stop listening for window changes');
    expect(keyListeners, 1, reason: 'the shared key subscription survives the old handler\'s cleanup');

    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    expect(core.connection.devices.whereType<HidDevice>(), hasLength(1));
  });
}
