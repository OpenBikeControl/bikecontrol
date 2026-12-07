import 'package:accessibility/accessibility.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On Android, Local (keyboard/touch through the accessibility service) can be
/// switched on next to a network method. When the accessibility service is not
/// running, Local is down — but the network link to the trainer app may still
/// be up. isTrainerConnected() used to answer with the service state alone, so
/// every key/touch-mapped action (MyWhoosh steering long presses) was rejected
/// with "No connection method is connected or active" while plain
/// OpenBikeControl buttons on the same controller went through.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const isRunningChannel = 'dev.flutter.pigeon.accessibility.Accessibility.isRunning';
  var serviceRunning = false;

  setUp(() async {
    debugHostPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = AndroidActions();
    serviceRunning = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      isRunningChannel,
      (_) async => Accessibility.pigeonChannelCodec.encodeMessage(<Object?>[serviceRunning]),
    );

    // MyWhoosh on this phone: "Connect directly over the network" plus Local.
    core.settings.setTrainerApp(MyWhoosh());
    await core.settings.setLastTarget(Target.thisDevice);
    await core.settings.setObpMdnsEnabled(true);
    core.settings.setLocalEnabled(true);
    core.obpMdnsEmulator.isConnected.value = false;
    core.local.isConnected.value = false;
  });

  tearDown(() {
    debugHostPlatformOverride = null;
    core.obpMdnsEmulator.isConnected.value = false;
    core.local.isConnected.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(isRunningChannel, null);
  });

  test('a connected network link counts even when the accessibility service is off', () async {
    expect(core.logic.showLocalControl, isTrue);
    expect(core.logic.canRunAndroidService, isTrue);
    core.obpMdnsEmulator.isConnected.value = true;

    expect(await core.logic.isTrainerConnected(), isTrue);
  });

  test('Local alone with the accessibility service off is not connected', () async {
    expect(await core.logic.isTrainerConnected(), isFalse);
  });

  test('Local alone with the accessibility service running is connected', () async {
    serviceRunning = true;

    expect(await core.logic.isTrainerConnected(), isTrue);
  });
}
