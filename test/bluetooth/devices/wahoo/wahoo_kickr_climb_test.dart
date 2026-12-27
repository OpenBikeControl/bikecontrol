import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_climb.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/utils/wahoo_climb.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  late WahooKickrClimb climb;
  late List<List<int>> writes;

  const moving = [0x01, 0x30, 0x01, 0x12, 0x00];
  const arrived = [0x01, 0x30, 0x01, 0x12, 0x01, 0xe8, 0x03];
  const position = [0x31, 0x12, 0x01, 0x00, 0x08];
  final stop = wahooClimbDirectStopBytes.toList();

  Future<void> notify(List<int> bytes) =>
      climb.processCharacteristic(wahooClimbDirectCharacteristicUuid, Uint8List.fromList(bytes));

  setUp(() {
    writes = [];
    core.actionHandler = StubActions();
    climb = WahooKickrClimb(BleDevice(name: 'KICKR CLIMB 8DC9', deviceId: 'climb'))
      ..direct = true
      ..debugWriteSink = (b) async => writes.add(b.toList());
  });

  test('a grade is sent as a go-to-grade command and recorded as applied', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      expect(writes.single, wahooClimbDirectGradeToBytes(500));
      expect(climb.inclineApplied.value, 500);
      climb.disconnect();
    });
  });

  test('the command is repeated while the mast is moving', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.elapse(const Duration(milliseconds: 1600));
      expect(writes, List.filled(4, wahooClimbDirectGradeToBytes(500)));
      climb.disconnect();
    });
  });

  test('on arrival the repeats end with a stop and the incline is reported', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      notify(moving);
      notify(position);
      async.elapse(const Duration(milliseconds: 500));
      expect(climb.inclineReported.value, isNull);
      notify(moving);
      notify(arrived);
      async.flushMicrotasks();
      expect(climb.inclineReported.value, 500);
      expect(writes.last, stop);
      final count = writes.length;
      async.elapse(const Duration(seconds: 10));
      expect(writes.length, count);
    });
  });

  test('a new grade while moving replaces the repeated command', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      notify(moving);
      climb.writeInclineRaw(-300);
      async.elapse(const Duration(milliseconds: 500));
      expect(writes, [
        wahooClimbDirectGradeToBytes(500),
        wahooClimbDirectGradeToBytes(-300),
        wahooClimbDirectGradeToBytes(-300),
      ]);
      climb.disconnect();
    });
  });

  test('an arrival answering the previous grade does not end the new move', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      // The answer to the first command is still on its way.
      climb.writeInclineRaw(1200);
      async.flushMicrotasks();
      notify(arrived);
      async.flushMicrotasks();
      expect(writes.contains(stop), isFalse);
      expect(climb.inclineReported.value, isNull);

      notify(moving);
      async.elapse(const Duration(milliseconds: 500));
      notify(arrived);
      async.flushMicrotasks();
      expect(climb.inclineReported.value, 1200);
      expect(writes.last, stop);
    });
  });

  test('gives up with a stop when the Climb never reports arrival', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.elapse(WahooKickrClimb.moveTimeout + const Duration(seconds: 5));
      expect(writes.last, stop);
      final count = writes.length;
      async.elapse(const Duration(seconds: 10));
      expect(writes.length, count);
    });
  });

  test('a refused command stops the repeats, is logged and fails later writes', () {
    fakeAsync((async) {
      final logs = <String>[];
      climb.actionStream.listen((n) {
        if (n is LogNotification) logs.add(n.message);
      });
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      notify([0x01, 0x30, 0x05]);
      async.elapse(const Duration(seconds: 5));
      expect(writes, [wahooClimbDirectGradeToBytes(500)]);
      expect(logs.single, contains('refused'));

      bool? ok;
      climb.writeInclineRaw(700).then((v) => ok = v);
      async.flushMicrotasks();
      expect(ok, isFalse);
      expect(climb.inclineApplied.value, 500);
    });
  });

  test('a momentary refusal ends this move, the next grade goes out again', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      notify([0x01, 0x30, 0x02]);
      async.elapse(const Duration(seconds: 5));
      expect(writes, [wahooClimbDirectGradeToBytes(500)]);

      bool? ok;
      climb.writeInclineRaw(700).then((v) => ok = v);
      async.flushMicrotasks();
      expect(ok, isTrue);
      expect(writes.last, wahooClimbDirectGradeToBytes(700));
    });
  });

  test('disconnecting ends the repeats', () {
    fakeAsync((async) {
      climb.writeInclineRaw(500);
      async.flushMicrotasks();
      climb.disconnect();
      async.elapse(const Duration(seconds: 5));
      expect(writes, [wahooClimbDirectGradeToBytes(500)]);
    });
  });

  test('without the direct service the tilt control point command is used', () async {
    climb.direct = false;
    await climb.writeInclineRaw(500);
    expect(writes.single, wahooClimbInclineToBytes(500));
  });
}
