import 'package:bike_control/services/workout/power_speed_model.dart';
import 'package:bike_control/services/workout/trainer_metrics.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fake {
  final power = ValueNotifier<int?>(null);
  final cadence = ValueNotifier<int?>(null);
  final speed = ValueNotifier<double?>(null);
  final hr = ValueNotifier<int?>(null);
  double? grade;
  double? mass;

  TrainerMetrics get metrics => TrainerMetrics(
    powerW: power,
    cadenceRpm: cadence,
    speedKph: speed,
    heartRateBpm: hr,
    gradePct: () => grade,
    massKg: mass == null ? null : () => mass!,
  );
}

void main() {
  test('idle → recording → idle, collects samples at tick rate', () async {
    fakeAsync((async) {
      final fake = _Fake();
      final rec = WorkoutRecorder(
        nowProvider: () =>
            DateTime.utc(2026, 4, 24, 10, 0, 0).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
        tick: const Duration(milliseconds: 100),
      );
      expect(rec.state.value, WorkoutState.idle);

      rec.start(fake.metrics);
      expect(rec.state.value, WorkoutState.recording);

      fake.power.value = 200;
      async.elapse(const Duration(milliseconds: 100));
      fake.power.value = 210;
      async.elapse(const Duration(milliseconds: 100));

      final result = rec.stop();
      expect(rec.state.value, WorkoutState.idle);
      expect(result.samples.length, greaterThanOrEqualTo(2));
      expect(result.samples.first.powerW, 200);
    });
  });

  test('pause skips samples and excludes time from active duration', () async {
    fakeAsync((async) {
      final fake = _Fake();
      final rec = WorkoutRecorder(
        nowProvider: () =>
            DateTime.utc(2026, 4, 24, 10, 0, 0).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
        tick: const Duration(milliseconds: 100),
      );

      rec.start(fake.metrics);
      fake.power.value = 100;
      async.elapse(const Duration(milliseconds: 300));

      rec.pause();
      expect(rec.state.value, WorkoutState.paused);
      final beforePause = rec.samples.length;
      async.elapse(const Duration(milliseconds: 500));
      expect(rec.samples.length, beforePause); // no new samples while paused

      rec.resume();
      fake.power.value = 150;
      async.elapse(const Duration(milliseconds: 200));

      final result = rec.stop();
      expect(result.activeDuration.inMilliseconds, inInclusiveRange(400, 600));
    });
  });

  group('health export bookkeeping', () {
    DateTime base() => DateTime.utc(2026, 4, 24, 10, 0, 0);

    test('pause intervals and end time are reported; a pause open at stop closes at the end', () {
      fakeAsync((async) {
        final fake = _Fake();
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(fake.metrics);
        async.elapse(const Duration(seconds: 10));
        rec.pause();
        async.elapse(const Duration(seconds: 5));
        rec.resume();
        async.elapse(const Duration(seconds: 10));
        rec.pause();
        async.elapse(const Duration(seconds: 3));

        final result = rec.stop();
        expect(result.endedAt, base().add(const Duration(seconds: 28)));
        expect(result.pauses, hasLength(2));
        expect(result.pauses[0].start, base().add(const Duration(seconds: 10)));
        expect(result.pauses[0].end, base().add(const Duration(seconds: 15)));
        expect(result.pauses[1].start, base().add(const Duration(seconds: 25)));
        expect(result.pauses[1].end, base().add(const Duration(seconds: 28)));
        expect(result.activeDuration, const Duration(seconds: 20));
      });
    });

    test('a backdated pause excludes the coast from active time', () {
      fakeAsync((async) {
        final fake = _Fake();
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(fake.metrics);
        async.elapse(const Duration(seconds: 30));
        // Pedalling stopped at 20 s; the pause is only detected at 30 s.
        rec.pause(at: base().add(const Duration(seconds: 20)));
        async.elapse(const Duration(seconds: 60));

        // Stopping at the pause start drops the trailing pause entirely.
        final result = rec.stop(at: base().add(const Duration(seconds: 20)));
        expect(result.activeDuration, const Duration(seconds: 20));
        expect(result.endedAt, base().add(const Duration(seconds: 20)));
        expect(result.pauses, isEmpty);
      });
    });

    test('samples carry whether heart rate came from Apple Health', () {
      fakeAsync((async) {
        final fake = _Fake();
        var fromHealth = true;
        final metrics = TrainerMetrics(
          powerW: fake.power,
          cadenceRpm: fake.cadence,
          speedKph: fake.speed,
          heartRateBpm: fake.hr,
          isHeartRateFromHealth: () => fromHealth,
        );
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        fake.hr.value = 120;
        rec.start(metrics);
        async.elapse(const Duration(seconds: 1));
        fromHealth = false;
        async.elapse(const Duration(seconds: 1));

        final result = rec.stop();
        expect(result.samples.map((s) => s.heartRateFromHealth), [true, false]);
      });
    });

    test('updateMetrics swaps the source mid-recording (trainer reconnected)', () {
      fakeAsync((async) {
        final first = _Fake()..power.value = 100;
        final second = _Fake()..power.value = 250;
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(first.metrics);
        async.elapse(const Duration(seconds: 1));
        rec.updateMetrics(second.metrics);
        async.elapse(const Duration(seconds: 1));

        expect(rec.samples.map((s) => s.powerW), [100, 250]);
        expect(rec.startedAt, base());
      });
    });
  });

  group('gear changes', () {
    DateTime base() => DateTime.utc(2026, 4, 24, 10, 0, 0);

    test('counts every rear and front shift while the ride runs, not before or after', () {
      fakeAsync((async) {
        final fake = _Fake();
        final gear = ValueNotifier<int>(12);
        final front = ValueNotifier<Object?>('small');
        final metrics = TrainerMetrics(
          powerW: fake.power,
          cadenceRpm: fake.cadence,
          speedKph: fake.speed,
          heartRateBpm: fake.hr,
          gear: gear,
          frontRing: front,
        );
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        gear.value = 13; // before the ride: not counted
        rec.start(metrics);
        gear.value = 14;
        gear.value = 15;
        front.value = 'large';
        async.elapse(const Duration(seconds: 2));
        rec.pause();
        gear.value = 14; // a shift while paused still happened on this ride
        rec.resume();
        expect(rec.gearChanges.value, 4);
        final result = rec.stop();
        expect(result.gearChanges, 4);
        expect(result.summary.gearChanges, 4);
        gear.value = 10; // after the ride: not counted
        expect(rec.gearChanges.value, 0);
      });
    });

    test('a reconnect that rebuilds the gear notifier is not a shift', () {
      fakeAsync((async) {
        final fake = _Fake();
        final first = ValueNotifier<int>(12);
        final second = ValueNotifier<int>(12);
        TrainerMetrics m(ValueNotifier<int> g) => TrainerMetrics(
          powerW: fake.power,
          cadenceRpm: fake.cadence,
          speedKph: fake.speed,
          heartRateBpm: fake.hr,
          gear: g,
        );
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(m(first));
        first.value = 15;
        rec.updateMetrics(m(second)); // fresh definition back at 12
        first.value = 16; // the old one is no longer listened to
        second.value = 13;
        expect(rec.stop().gearChanges, 2);
      });
    });

    test('each sample carries the gear it was ridden in', () {
      fakeAsync((async) {
        final fake = _Fake();
        final gear = ValueNotifier<int>(12);
        final metrics = TrainerMetrics(
          powerW: fake.power,
          cadenceRpm: fake.cadence,
          speedKph: fake.speed,
          heartRateBpm: fake.hr,
          gear: gear,
        );
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(metrics);
        async.elapse(const Duration(seconds: 1));
        gear.value = 14;
        async.elapse(const Duration(seconds: 2));
        expect(rec.stop().samples.map((s) => s.gear), [12, 14, 14]);
      });
    });

    test('without a gear source samples have no gear', () {
      fakeAsync((async) {
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(_Fake().metrics);
        async.elapse(const Duration(seconds: 2));
        expect(rec.stop().samples.map((s) => s.gear), [null, null]);
      });
    });

    test('without a gear source the count stays unknown', () {
      fakeAsync((async) {
        final rec = WorkoutRecorder(nowProvider: () => base().add(async.elapsed));
        rec.start(_Fake().metrics);
        async.elapse(const Duration(seconds: 1));
        expect(rec.stop().summary.gearChanges, isNull);
      });
    });
  });

  test("each sample carries the trainer app's grade, none where it sends none", () {
    fakeAsync((async) {
      final fake = _Fake();
      final rec = WorkoutRecorder(
        nowProvider: () => DateTime.utc(2026, 10, 29, 9).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
        tick: const Duration(milliseconds: 100),
      );
      rec.start(fake.metrics);
      fake.grade = 4.5;
      async.elapse(const Duration(milliseconds: 100));
      fake.grade = null;
      async.elapse(const Duration(milliseconds: 100));
      final result = rec.stop();
      expect(result.samples[0].gradePct, 4.5);
      expect(result.samples[1].gradePct, isNull);
    });
  });

  group('speed', () {
    WorkoutRecorder recorder(FakeAsync async) => WorkoutRecorder(
      nowProvider: () => DateTime.utc(2026, 11, 8, 9).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
    );

    test('comes from power, weight and grade when the weight is known, not from the trainer', () {
      fakeAsync((async) {
        final fake = _Fake()..mass = 85;
        final rec = recorder(async);
        rec.start(fake.metrics);
        fake.power.value = 200;
        fake.speed.value = 18; // what cadence x gear made of it
        fake.grade = 0;
        async.elapse(const Duration(minutes: 5));
        final last = rec.stop().samples.last;
        final model = PowerSpeedModel();
        for (var i = 0; i < 300; i++) {
          model.step(powerW: 200, gradePct: 0, massKg: 85, seconds: 1);
        }
        expect(last.speedKph, closeTo(model.speedKph, 0.1));
        expect(last.speedKph, isNot(closeTo(18, 1)));
      });
    });

    test('a climb at the same power is slower', () {
      fakeAsync((async) {
        final flat = _Fake()..mass = 85;
        final climb = _Fake()..mass = 85;
        final a = recorder(async)..start(flat.metrics);
        final b = recorder(async)..start(climb.metrics);
        flat.power.value = climb.power.value = 250;
        flat.grade = 0;
        climb.grade = 6;
        async.elapse(const Duration(minutes: 3));
        expect(b.stop().samples.last.speedKph!, lessThan(a.stop().samples.last.speedKph!));
      });
    });

    test("is the trainer's own without a known weight", () {
      fakeAsync((async) {
        final fake = _Fake();
        final rec = recorder(async);
        rec.start(fake.metrics);
        fake.power.value = 200;
        fake.speed.value = 27.5;
        async.elapse(const Duration(seconds: 3));
        expect(rec.stop().samples.last.speedKph, 27.5);
      });
    });

    test("is the trainer's own while no power comes in", () {
      fakeAsync((async) {
        final fake = _Fake()..mass = 85;
        final rec = recorder(async);
        rec.start(fake.metrics);
        fake.speed.value = 22;
        async.elapse(const Duration(seconds: 3));
        expect(rec.stop().samples.last.speedKph, 22);
      });
    });

    test('starts from standstill again after a pause', () {
      fakeAsync((async) {
        final fake = _Fake()..mass = 85;
        final rec = recorder(async);
        rec.start(fake.metrics);
        fake.power.value = 250;
        fake.grade = 0;
        async.elapse(const Duration(minutes: 2));
        rec.pause();
        async.elapse(const Duration(minutes: 1));
        rec.resume();
        async.elapse(const Duration(seconds: 1));
        expect(rec.stop().samples.last.speedKph!, lessThan(15));
      });
    });
  });

  test('screenshots taken during a ride end up in its result, none outside one', () {
    fakeAsync((async) {
      final fake = _Fake();
      final t0 = DateTime.utc(2026, 11, 30, 10);
      final rec = WorkoutRecorder(
        nowProvider: () => t0.add(async.elapsed),
        tick: const Duration(milliseconds: 100),
      );

      expect(rec.addScreenshot('/pics/before.jpg'), isFalse, reason: 'no ride yet');

      rec.start(fake.metrics);
      async.elapse(const Duration(seconds: 2));
      expect(rec.addScreenshot('/pics/a.jpg'), isTrue);
      rec.pause();
      expect(rec.addScreenshot('/pics/b.jpg', at: t0.add(const Duration(seconds: 5))), isTrue);
      final result = rec.stop();

      expect(result.screenshots.map((s) => s.path), ['/pics/a.jpg', '/pics/b.jpg']);
      expect(result.screenshots.first.takenAt, t0.add(const Duration(seconds: 2)));
      expect(result.screenshots.last.takenAt, t0.add(const Duration(seconds: 5)));
      expect(result.summary.screenshots, result.screenshots);

      expect(rec.addScreenshot('/pics/after.jpg'), isFalse);
      rec.start(fake.metrics);
      expect(rec.stop().screenshots, isEmpty, reason: 'the next ride starts without the last one\'s');
    });
  });

  test('live stats: average power, latest speed and distance as the ride goes; cleared on stop', () async {
    fakeAsync((async) {
      final fake = _Fake();
      final rec = WorkoutRecorder(
        nowProvider: () =>
            DateTime.utc(2026, 4, 24, 10, 0, 0).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
      );
      expect(rec.live.value, isNull);
      rec.start(fake.metrics);
      fake.power.value = 200;
      fake.speed.value = 36;
      async.elapse(const Duration(seconds: 1));
      fake.power.value = 300;
      async.elapse(const Duration(seconds: 1));
      final live = rec.live.value!;
      expect(live.avgPowerW, 250);
      expect(live.speedKph, 36);
      // 36 km/h for 2 s = 20 m.
      expect(live.distanceKm, closeTo(0.02, 1e-9));
      rec.stop();
      expect(rec.live.value, isNull);
    });
  });

  test('live stats without speed have no distance', () async {
    fakeAsync((async) {
      final fake = _Fake();
      final rec = WorkoutRecorder(
        nowProvider: () =>
            DateTime.utc(2026, 4, 24, 10, 0, 0).add(Duration(milliseconds: async.elapsed.inMilliseconds)),
      );
      rec.start(fake.metrics);
      fake.power.value = 150;
      async.elapse(const Duration(seconds: 2));
      expect(rec.live.value!.distanceKm, isNull);
      expect(rec.live.value!.avgPowerW, 150);
      rec.stop();
    });
  });
}
