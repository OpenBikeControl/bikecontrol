import 'package:bike_control/services/trainer_simulation/trainer_simulation.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// Decodes an FTMS 0x11 write into (wind m/s·1000, grade 0.01%, Crr, Cw).
({int wind, int grade, int crr, int cw}) _decode(List<int> w) {
  int s16(int lo, int hi) => (lo | (hi << 8)).toSigned(16);
  return (wind: s16(w[1], w[2]), grade: s16(w[3], w[4]), crr: w[5], cw: w[6]);
}

void main() {
  late List<List<int>> writes;
  late bool appConnected;
  late TrainerSimulation sim;

  setUp(() {
    writes = [];
    appConnected = false;
    sim = TrainerSimulation(
      write: (bytes) {
        writes.add(bytes);
        return true;
      },
      trainerAppConnected: () => appConnected,
    );
  });

  test('sends FTMS Set Indoor Bike Simulation Parameters like a trainer app', () {
    fakeAsync((async) {
      sim.start();
      async.elapse(const Duration(seconds: 1));
      expect(writes, isNotEmpty);
      final w = writes.last;
      expect(w, hasLength(7));
      expect(w[0], 0x11);
      final p = _decode(w);
      expect(p.wind, 0);
      expect(p.crr, 40, reason: 'Crr 0.004');
      expect(p.cw, 51, reason: 'CdA 0.51');
      sim.stop();
    });
  });

  test('rides a 3-minute up-and-down route within the Rizer range, then stops level', () {
    fakeAsync((async) {
      sim.start();
      final grades = <int>[];
      while (sim.isRunning.value) {
        grades.add(sim.grade.value!);
        async.elapse(const Duration(seconds: 1));
      }
      expect(grades.length, 180, reason: 'three minutes');
      final maxGrade = grades.reduce((a, b) => a > b ? a : b);
      final minGrade = grades.reduce((a, b) => a < b ? a : b);
      expect(maxGrade, inInclusiveRange(1200, 2000), reason: 'a steep wall');
      expect(minGrade, inInclusiveRange(-1000, -700), reason: 'a real descent');
      var climbs = 0;
      for (var i = 1; i < grades.length; i++) {
        expect(
          (grades[i] - grades[i - 1]).abs(),
          lessThanOrEqualTo(110),
          reason: 'at most ~1%/s, so the incline device keeps up (second $i)',
        );
        if (grades[i - 1] < 1000 && grades[i] >= 1000) climbs++;
      }
      expect(climbs, 2, reason: 'two climbs past 10%');
      expect(_decode(writes.last).grade, 0, reason: 'levels the Rizer at the end');
      expect(sim.grade.value, isNull);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('holds off while a real trainer app drives the trainer', () {
    fakeAsync((async) {
      appConnected = true;
      sim.start();
      async.elapse(const Duration(seconds: 5));
      expect(writes, isEmpty);
      expect(sim.elapsedSeconds.value, 0);
      appConnected = false;
      async.elapse(const Duration(seconds: 1));
      expect(writes, isNotEmpty);
      sim.stop();
    });
  });

  test('stopping early levels the trainer and leaves no timer behind', () {
    fakeAsync((async) {
      sim.start();
      async.elapse(const Duration(seconds: 45));
      expect(sim.grade.value, greaterThan(0));

      sim.stop();
      expect(sim.isRunning.value, isFalse);
      expect(sim.grade.value, isNull);
      expect(_decode(writes.last).grade, 0);
      async.elapse(const Duration(seconds: 5));
      expect(async.pendingTimers, isEmpty);
    });
  });
}
