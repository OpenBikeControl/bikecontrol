// The assistant's setup lists the connection methods in use — the ones
// switched on and offered for the current trainer app and target — not every
// switch still stored from an earlier app or target.
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/grimpa.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../widget_snapshot.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureSnapshotAppState);

  tearDown(() async {
    debugHostPlatformOverride = null;
    core.actionHandler = StubActions();
    await core.settings.setObpBrowserEnabled(false);
    await core.settings.setObpBleEnabled(false);
  });

  Future<void> on(TargetPlatform platform, SupportedApp app, Target target) async {
    // The target first, on the real host: setting it re-initialises the
    // platform's actions, and staged ones would call a plugin.
    debugHostPlatformOverride = null;
    core.settings.setTrainerApp(app);
    await core.settings.setLastTarget(target);
    debugHostPlatformOverride = platform;
  }

  test('a browser app on this computer: the browser extension is the method in use', () async {
    await on(TargetPlatform.macOS, Grimpa(), Target.thisDevice);
    await core.settings.setObpBrowserEnabled(true);
    await core.settings.setObpBleEnabled(true);

    expect(activeConnectionMethods(), contains('Browser extension'));
    expect(
      activeConnectionMethods(),
      isNot(contains('OpenBikeControl (Bluetooth)')),
      reason: 'hidden for an app on this computer, though its switch is still on',
    );
    expect((await riderSetupContext())['connection_methods'], activeConnectionMethods());
  });

  test('the same switches with the app on another device: Bluetooth, not the browser extension', () async {
    await on(TargetPlatform.macOS, Grimpa(), Target.otherDevice);
    await core.settings.setObpBrowserEnabled(true);
    await core.settings.setObpBleEnabled(true);

    expect(activeConnectionMethods(), contains('OpenBikeControl (Bluetooth)'));
    expect(activeConnectionMethods(), isNot(contains('Browser extension')));
  });
}
