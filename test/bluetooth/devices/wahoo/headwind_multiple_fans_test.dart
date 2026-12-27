import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// Riders with two Headwinds: one button press moves both fans.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, List<List<int>>> writes;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    writes = {};
  });

  WahooKickrHeadwind fan(String id) {
    writes[id] = [];
    return WahooKickrHeadwind(BleDevice(deviceId: id, name: 'HEADWIND'))
      ..debugWriteSink = ((Uint8List b) async => writes[id]!.add(b.toList()))
      ..heartRateProvider = () => 170;
  }

  KeyPair press(InGameAction action, {int? value}) => KeyPair(
    buttons: const [],
    physicalKey: null,
    logicalKey: null,
    inGameAction: action,
    inGameActionValue: value,
  );

  test('speed up moves every fan', () async {
    final a = fan('hw-1');
    final b = fan('hw-2');

    final result = await WahooKickrHeadwind.handleKeypairOnAll(
      [a, b],
      press(InGameAction.headwindSpeedInc),
      isKeyDown: true,
    );

    expect(result, isA<Success>());
    expect(a.speed.value, 25);
    expect(b.speed.value, 25);
    expect(writes['hw-2'], [
      [0x04, 0x04],
      [0x02, 25],
    ]);
  });

  test('fans that drifted apart come back in step with the first', () async {
    final a = fan('hw-1');
    final b = fan('hw-2');
    await a.setSpeed(50);
    await b.setSpeed(0);

    await WahooKickrHeadwind.handleKeypairOnAll([a, b], press(InGameAction.headwindSpeedDec), isKeyDown: true);

    expect(a.speed.value, 25);
    expect(b.speed.value, 25);
  });

  test('a set speed goes to every fan', () async {
    final a = fan('hw-1');
    final b = fan('hw-2');

    await WahooKickrHeadwind.handleKeypairOnAll([a, b], press(InGameAction.headwindSpeed, value: 75), isKeyDown: true);

    expect(a.speed.value, 75);
    expect(b.speed.value, 75);
  });

  test('heart-rate mode puts every fan on the heart rate', () async {
    final a = fan('hw-1');
    final b = fan('hw-2');

    await WahooKickrHeadwind.handleKeypairOnAll([a, b], press(InGameAction.headwindHeartRateMode), isKeyDown: true);
    await pumpEventQueue();

    expect(a.followsHeartRate, isTrue);
    expect(b.followsHeartRate, isTrue);
    await a.setFollow(HeadwindFollow.none);
    await b.setFollow(HeadwindFollow.none);
  });

  test('heart-rate mode with no heart rate in BikeControl puts every fan in its own heart-rate mode', () async {
    final a = fan('hw-1')..heartRateProvider = () => null;
    final b = fan('hw-2')..heartRateProvider = () => null;

    await WahooKickrHeadwind.handleKeypairOnAll([a, b], press(InGameAction.headwindHeartRateMode), isKeyDown: true);
    await pumpEventQueue();

    expect(a.followsHeartRate, isFalse);
    expect(b.followsHeartRate, isFalse);
    expect(writes['hw-1'], [
      [0x04, 0x02],
    ]);
    expect(writes['hw-2'], [
      [0x04, 0x02],
    ]);
  });

  test('key up leaves the other fans alone', () async {
    final a = fan('hw-1');
    final b = fan('hw-2');

    await WahooKickrHeadwind.handleKeypairOnAll([a, b], press(InGameAction.headwindSpeedInc), isKeyDown: false);

    expect(writes['hw-2'], isEmpty);
  });
}
