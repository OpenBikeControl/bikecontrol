// A Bluetooth media remote or HID keyboard reaches BikeControl on Android
// through the accessibility service. That works whether the trainer app runs
// on this device (AndroidActions) or on another one (RemoteActions).
import 'package:accessibility/accessibility.dart';
import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/remote.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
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
  late int keyListeners;

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.connection.devices.clear();
    calls = [];
    keyListeners = 0;

    for (final method in ['setHandledKeys', 'ignoreHidDevices', 'hasPermission']) {
      messenger.setMockMessageHandler('${plugin}Accessibility.$method', (_) async {
        calls.add(method);
        return const StandardMessageCodec().encodeMessage(<Object?>[method == 'hasPermission' ? true : null]);
      });
    }
    messenger.setMockMessageHandler(
      '${plugin}EventChannelMethods.streamEvents',
      (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
    );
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
    await core.settings.setLastTarget(Target.otherDevice);
    expect(core.actionHandler, isA<RemoteActions>());
    await pumpEventQueue();

    await sendKey('KEYCODE_MEDIA_NEXT', down: true);
    await sendKey('KEYCODE_MEDIA_NEXT', down: false);

    final hid = core.connection.devices.whereType<HidDevice>().where((d) => d.name == source).toList();
    expect(hid, hasLength(1), reason: 'remote mode must not drop keys from the accessibility service');
    expect(hid.single.availableButtons.map((b) => b.name), contains('KEYCODE_MEDIA_NEXT'));
    expect(calls, contains('setHandledKeys'), reason: 'the service must know which keys to take in the background');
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

    expect(calls, contains('ignoreHidDevices'));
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
}
