import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/tacx/tacx_alpine.dart';
import 'package:bike_control/bluetooth/devices/tacx/tacx_alpine_protocol.dart';
import 'package:bike_control/bluetooth/emulation/profiles/tacx_profiles.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

Uint8List b(List<int> bytes) => Uint8List.fromList(bytes);

void main() {
  setUp(() => core.actionHandler = StubActions());

  group('protocol', () {
    test('steering frames recorded from a real Alpine', () {
      expect(tacxAlpineSteeringPercent(b([0x00, 0xf5, 0xff])), closeTo(-1.1, 1e-9));
      expect(tacxAlpineSteeringPercent(b([0x00, 0x18, 0xfc])), -100);
      expect(tacxAlpineSteeringPercent(b([0x00, 0xe8, 0x03])), 100);
      expect(tacxAlpineSteeringPercent(b([0x00, 0xf5])), isNull);
    });

    test('incline is manual mode, int16 LE 0.01% and clamped to the Alpine range', () {
      expect(tacxAlpineInclineToBytes(500), [0x1b, 0x01, 0xf4, 0x01]);
      expect(tacxAlpineInclineToBytes(-250), [0x1b, 0x01, 0x06, 0xff]);
      expect(tacxAlpineInclineToBytes(9000), tacxAlpineInclineToBytes(2500));
      expect(tacxAlpineInclineToBytes(-9000), tacxAlpineInclineToBytes(-1000));
    });

    test('replies', () {
      // Recorded while the Alpine stood at +2%.
      expect(tacxAlpineReportedIncline001(b([0x02, 0x01, 0x14, 0x00])), 200);
      expect(tacxAlpineReportedIncline001(b([0x02, 0x01, 0xe7, 0xff])), -250);
      expect(tacxAlpineResult(b([0x20, 0x1b, 0x03]), tacxAlpineSetInclineOpcode), 3);
      expect(tacxAlpineResult(b([0x20, 0x1a, 0x01]), tacxAlpineSetInclineOpcode), isNull);
    });
  });

  group('steering', () {
    late TacxAlpine device;
    Future<void> steer(double percent) =>
        device.processCharacteristic(tacxAlpineSteeringUuid, b(tacxAlpineSteeringFrame(percent)));

    setUp(() async {
      device = TacxAlpine(BleDevice(name: 'Alpine 12345', deviceId: 'alpine'));
      for (var i = 0; i < 10; i++) {
        await steer(-1);
      }
    });

    test('learns the center; the gauge is positive to the left', () async {
      expect(device.steeringCalibrated.value, isTrue);
      await steer(19); // 20% right of center
      expect(device.steeringAngle.value, closeTo(-9, 1e-9));
      await steer(-1);
      await steer(-21);
      expect(device.steeringAngle.value, isPositive);
    });

    test('ignores a single stray full-lock sample', () async {
      await steer(-100);
      expect(device.steeringAngle.value, 0);
      await steer(-1);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(device.steeringAngle.value, 0);
    });

    test('follows a real fast turn once the next sample confirms it', () async {
      await steer(90);
      expect(device.steeringAngle.value, 0);
      await steer(100);
      expect(device.steeringAngle.value, lessThan(-40));
    });

    test('follows a fast turn that then holds still', () async {
      await steer(100);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(device.steeringAngle.value, lessThan(-40));
    });

    test('back at the center, presses still pending are dropped', () async {
      final presses = <ButtonNotification>[];
      final subscription = device.actionStream
          .where((event) => event is ButtonNotification)
          .cast<ButtonNotification>()
          .listen(presses.add);
      await steer(38);
      await steer(-1);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(presses, isEmpty);
      await steer(38);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(presses, isNotEmpty, reason: 'the next turn steers again');
      await subscription.cancel();
    });

    test('recalibrate learns a new center', () async {
      device.recalibrate();
      expect(device.steeringCalibrated.value, isFalse);
      for (var i = 0; i < 10; i++) {
        await steer(7);
      }
      await steer(7);
      expect(device.steeringAngle.value, 0);
    });
  });

  group('incline', () {
    test('a refusal counts as not written', () async {
      final device = TacxAlpine(BleDevice(name: 'Alpine 12345', deviceId: 'alpine'));
      var result = kTacxAlpineSuccess;
      device.debugWriteSink = (bytes) =>
          device.processCharacteristic(tacxAlpineControlPointUuid, b([0x20, bytes[0], result]));
      expect(await device.writeInclineRaw(300), isTrue);
      expect(device.inclineApplied.value, 300);
      result = 4;
      expect(await device.writeInclineRaw(600), isFalse);
      expect(device.inclineApplied.value, 300);
    });

    test('nothing is sent before the control point is known', () async {
      final device = TacxAlpine(BleDevice(name: 'Alpine 12345', deviceId: 'alpine'));
      expect(await device.writeInclineRaw(300), isFalse);
    });
  });
}
