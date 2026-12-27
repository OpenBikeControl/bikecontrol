// The left Click V2 stays usable by restarting about once a minute, until it
// disconnects.
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/emulation/emulated_peripherals.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show ClickLogic, Opcode, propPrefs;

import 'harness/test_env.dart';

int _restarts(FakePeripheral puck) => puck.writes.where((w) => w.value.first == Opcode.RESET.value).length;

Future<void> main() async {
  final env = await IntegrationEnv.setUp();

  late FakePeripheral puck;
  late ZwiftClickV2LeftSide left;

  setUp(() async {
    await env.resetState();
    propPrefs.initialize(core.settings.prefs);
    core.actionHandler = StubActions()..supportedApp = MyWhoosh();
    await core.settings.setClickV2OnboardingDone(true);
    puck = buildZwiftClickV2(sideCode: ZwiftConstants.CLICK_V2_LEFT_SIDE);
    env.ble.addPeripheral(puck);
    left = ZwiftClickV2LeftSide(puck.scanResult);
  });

  tearDown(() async {
    ClickLogic.resetTimer();
    await env.resetConnection();
  });

  void connect(FakeAsync async) {
    left.connect();
    async.elapse(const Duration(seconds: 1));
    expect(puck.isConnected, isTrue);
  }

  test('the restart loop runs although the puck never answers', () {
    fakeAsync((async) {
      connect(async);
      async.elapse(const Duration(seconds: 60));
      expect(_restarts(puck), 1);
    });
  });

  test('a left puck that disconnects is not restarted any more', () {
    fakeAsync((async) {
      connect(async);
      left.disconnect();
      async.elapse(const Duration(minutes: 3));
      expect(_restarts(puck), 0);
    });
  });

  test('an 0xEA 0x05 report overrides the 59 s fallback interval', () {
    fakeAsync((async) {
      connect(async);
      final payload = <int>[10, 12, ...'000000000000'.codeUnits, 16, 0, 24, 0x82, 4, 32, 0, 40, 8, 48, 0];
      left.processCharacteristic(
        ZwiftConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID,
        Uint8List.fromList([0xff, 5, 0, 0xea, 5, payload.length, ...payload]),
      );
      async.elapse(const Duration(seconds: 538));
      expect(_restarts(puck), 0);
      async.elapse(const Duration(seconds: 1));
      expect(_restarts(puck), 1);
    });
  });
}
