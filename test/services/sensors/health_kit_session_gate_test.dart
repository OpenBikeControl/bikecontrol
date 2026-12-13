import 'package:bike_control/services/sensors/fake_health_kit_channel.dart';
import 'package:bike_control/services/sensors/health_kit_channel.dart';
import 'package:bike_control/services/sensors/health_kit_sensor_source.dart';
import 'package:bike_control/services/sensors/health_kit_session_gate.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHealthKitChannel channel;
  late HealthKitSensorSource source;
  late HealthKitSessionGate gate;
  late bool registered;
  late bool inUse;
  late DateTime now;

  setUp(() async {
    channel = FakeHealthKitChannel();
    source = HealthKitSensorSource(channel: channel);
    registered = true;
    inUse = false;
    now = DateTime.utc(2026, 12, 10);
    gate = HealthKitSessionGate(
      source: () => registered ? source : null,
      isInUse: () => inUse,
      now: () => now,
    );
    await source.start();
  });

  Future<void> background() async {
    gate.onLifecycleState(AppLifecycleState.inactive);
    gate.onLifecycleState(AppLifecycleState.hidden);
    gate.onLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
  }

  Future<void> resume() async {
    gate.onLifecycleState(AppLifecycleState.inactive);
    gate.onLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
  }

  Future<void> tick() async {
    gate.sync();
    await pumpEventQueue();
  }

  test('leaving the app with nothing using the heart rate ends the session', () async {
    await background();

    expect(channel.stopCalls, 1);
    expect(source.isRunning, isFalse);
  });

  test('coming back starts it again', () async {
    await background();
    await resume();

    expect(channel.startCalls, 2);
    expect(source.isRunning, isTrue);
  });

  test('a ride in the background keeps the session', () async {
    inUse = true;
    await background();
    await tick();

    expect(channel.stopCalls, 0);
  });

  test('in the foreground it runs without anything using it', () async {
    await tick();

    expect(channel.stopCalls, 0);
  });

  test('inactive (a call banner, the control centre) does not end it', () async {
    gate.onLifecycleState(AppLifecycleState.inactive);
    await tick();

    expect(channel.stopCalls, 0);
  });

  test('the trainer going away in the background ends it after the grace time, not at once', () async {
    inUse = true;
    await background();
    inUse = false;
    now = now.add(HealthKitSessionGate.grace - const Duration(seconds: 1));
    await tick();
    expect(channel.stopCalls, 0, reason: 'a short drop must not cost the rider their heart rate');

    now = now.add(const Duration(seconds: 2));
    await tick();
    await tick();
    expect(channel.stopCalls, 1);
  });

  test('a use that ended before leaving gets no grace: the app may be closed right away', () async {
    inUse = true;
    await tick();
    inUse = false;
    await background();

    expect(channel.stopCalls, 1);
  });

  test('a trainer connecting in the background starts it again', () async {
    await background();
    inUse = true;
    await tick();
    await tick();

    expect(channel.startCalls, 2);
  });

  test('started in the background and degraded to passive: retried on resume', () async {
    await background();
    inUse = true;
    await tick();
    channel.emitMode(HealthKitMode.passive);
    await pumpEventQueue();

    await resume();

    expect(channel.startCalls, 3);
    expect(source.isRunning, isTrue);
  });

  test('not registered: nothing is started', () async {
    await background();
    registered = false;
    await resume();

    expect(channel.startCalls, 1);
  });
}
