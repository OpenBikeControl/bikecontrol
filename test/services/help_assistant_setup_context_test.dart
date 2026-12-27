// The assistant's setup lists the connection methods in use — the ones
// switched on and offered for the current trainer app and target — not every
// switch still stored from an earlier app or target.
import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/grimpa.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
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
    await core.settings.setBc2BleEnabled(false);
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

  test('MyWhoosh on another device over Bluetooth: the BC2 shifter is the method in use', () async {
    await on(TargetPlatform.android, MyWhoosh(), Target.otherDevice);
    await core.settings.setBc2BleEnabled(true);

    expect(activeConnectionMethods(), contains('Bluetooth (CYCPLUS BC2)'));
  });

  test('tells the server which app links this version opens', () async {
    expect((await riderSetupContext())['app_links'], [for (final l in AssistantAppLink.values) l.path]);
  });

  test('names the devices waiting for setup or an unlock, and nothing when none is', () {
    expect(setupNeeds([_Device('Ready', null)]), isEmpty);
    expect(
      setupNeeds([
        _Device('Zwift Click V2 (left)', DeviceSetupNeed.unlock),
        _Device('SRAM AXS', DeviceSetupNeed.setup),
      ]),
      [
        'Zwift Click V2 (left): unlock',
        'SRAM AXS: setup',
      ],
    );
  });
}

class _Device extends BaseDevice {
  _Device(super.name, this._need) : super(uniqueId: 'fake', availableButtons: [], icon: Icons.gamepad);

  final DeviceSetupNeed? _need;

  @override
  DeviceSetupNeed? get setupNeed => _need;

  @override
  Future<void> connect() async {}
}
