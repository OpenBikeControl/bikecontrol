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
  late double? speed;
  late bool appConnected;
  late TrainerSimulation sim;

  setUp(() {
    writes = [];
    speed = 30;
    appConnected = false;
    sim = TrainerSimulation(
      write: (bytes) {
        writes.add(bytes);
        return true;
      },
      speedKph: () => speed,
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

  test('rides the route by distance: proper climbs and descents within the Rizer range', () {
    fakeAsync((async) {
      sim.start();
      final grades = <int>[];
      // 30 km/h for an hour covers the loop at least once.
      for (var i = 0; i < 3600; i++) {
        async.elapse(const Duration(seconds: 1));
        grades.add(_decode(writes.last).grade);
      }
      final maxGrade = grades.reduce((a, b) => a > b ? a : b);
      final minGrade = grades.reduce((a, b) => a < b ? a : b);
      expect(maxGrade, greaterThanOrEqualTo(1200), reason: 'a steep wall');
      expect(maxGrade, lessThanOrEqualTo(2000));
      expect(minGrade, lessThanOrEqualTo(-700), reason: 'a real descent');
      expect(minGrade, greaterThanOrEqualTo(-1000));
      for (var i = 1; i < grades.length; i++) {
        expect(
          (grades[i] - grades[i - 1]).abs(),
          lessThanOrEqualTo(150),
          reason: 'grade changes gradually, like a real road (second $i)',
        );
      }
      expect(sim.distanceM.value, greaterThan(TrainerSimulation.routeLengthM), reason: 'loops');
      sim.stop();
    });
  });

  test('stands still while the rider does not pedal', () {
    fakeAsync((async) {
      speed = null;
      sim.start();
      async.elapse(const Duration(seconds: 10));
      expect(sim.distanceM.value, 0);
      speed = 36; // 10 m/s
      async.elapse(const Duration(seconds: 10));
      expect(sim.distanceM.value, closeTo(100, 0.01));
      sim.stop();
    });
  });

  test('holds off while a real trainer app drives the trainer', () {
    fakeAsync((async) {
      appConnected = true;
      sim.start();
      async.elapse(const Duration(seconds: 5));
      expect(writes, isEmpty);
      expect(sim.distanceM.value, 0);
      appConnected = false;
      async.elapse(const Duration(seconds: 1));
      expect(writes, isNotEmpty);
      sim.stop();
    });
  });

  test('levels the trainer on stop and leaves no timer behind', () {
    fakeAsync((async) {
      sim.start();
      async.elapse(const Duration(minutes: 3));
      expect(sim.isRunning.value, isTrue);
      expect(sim.grade.value, isNotNull);

      sim.stop();
      expect(sim.isRunning.value, isFalse);
      expect(sim.grade.value, isNull);
      expect(_decode(writes.last).grade, 0, reason: 'flat again, so the Rizer comes back level');
      async.elapse(const Duration(seconds: 5));
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('grade on the route is continuous around the loop seam', () {
    final end = TrainerSimulation.gradeAt(TrainerSimulation.routeLengthM - 0.01);
    final start = TrainerSimulation.gradeAt(0);
    expect((end - start).abs(), lessThanOrEqualTo(1));
  });
}
