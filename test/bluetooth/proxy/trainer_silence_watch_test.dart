import 'dart:io' show sleep;

import 'package:bike_control/bluetooth/devices/proxy/trainer_silence_watch.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fires once per silence and re-arms only after the trainer streamed again', () {
    fakeAsync((async) {
      var fired = 0;
      final watch = TrainerSilenceWatch(onSilent: () => fired++);
      void stream(int frames) {
        for (var i = 0; i < frames; i++) {
          watch.frame(moving: true);
        }
      }

      stream(10);
      async.elapse(const Duration(seconds: 19));
      expect(fired, 0);
      async.elapse(const Duration(seconds: 1));
      expect(fired, 1);
      expect(watch.isSilent, isTrue);

      stream(1);
      expect(watch.isSilent, isFalse);
      async.elapse(const Duration(minutes: 5));
      expect(fired, 1);

      stream(10);
      async.elapse(const Duration(seconds: 20));
      expect(fired, 2);
      expect(async.periodicTimerCount, 0);
    });
  });

  test('reset disarms it', () {
    fakeAsync((async) {
      var fired = 0;
      final watch = TrainerSilenceWatch(onSilent: () => fired++);
      for (var i = 0; i < 20; i++) {
        watch.frame(moving: true);
      }
      watch.reset();
      async.elapse(const Duration(minutes: 5));
      expect(fired, 0);
      expect(async.periodicTimerCount, 0);
    });
  });

  test('time the app was suspended does not count as silence', () async {
    // Real time: blocking the isolate is what a suspension does to its timers.
    var fired = 0;
    final watch = TrainerSilenceWatch(
      onSilent: () => fired++,
      silentTicks: 20,
      tick: const Duration(milliseconds: 20),
      minFrames: 1,
    );
    addTearDown(watch.reset);
    watch.frame(moving: true);
    sleep(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(fired, 0);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(fired, 1, reason: 'silence after the resume still counts');
  });
}
