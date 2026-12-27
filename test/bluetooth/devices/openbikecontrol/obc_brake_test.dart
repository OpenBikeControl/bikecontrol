// OpenBikeControl 0x1A Brake as a strength from an analog input: the value's
// encoding, who gets it, and how the broadcaster paces it.
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSink implements BrakeSink {
  _FakeSink(AppInfo? app) : connectedApp = ValueNotifier(app);

  @override
  final ValueNotifier<AppInfo?> connectedApp;

  bool connected = true;

  @override
  bool get canSendBrake => connected && connectedApp.value != null;

  final List<int> sent = [];

  /// When set, each send is stamped with the (fake) time it went out.
  Duration Function()? clock;
  final List<Duration> sentAt = [];

  @override
  Future<void> sendBrake(int value) async {
    sent.add(value);
    if (clock != null) sentAt.add(clock!());
  }
}

AppInfo _app(List<int> ids) => OpenBikeProtocolParser.parseAppInfo(
  Uint8List.fromList([
    OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
    0x01,
    3,
    ...'app'.codeUnits,
    1,
    ...'1'.codeUnits,
    ids.length,
    ...ids,
  ]),
);

const _step = Duration(milliseconds: 100);

void main() {
  group('encodeBrake (0 released .. 1 full)', () {
    int enc(double? x) => OpenBikeProtocolParser.encodeBrake(x);

    test('released is 0x00', () {
      expect(enc(0), 0x00);
      expect(enc(0.004), 0x00, reason: 'below half a percent');
    });
    test('percent + 1: 1 % is 0x02, 100 % is 0x65', () {
      expect(enc(0.01), 0x02);
      expect(enc(0.005), 0x02);
      expect(enc(0.5), 0x33);
      expect(enc(0.99), 0x64);
      expect(enc(1), 0x65);
    });
    test('beyond full travel stays at 100 %', () {
      expect(enc(2), 0x65);
      expect(enc(-1), 0x00);
    });
    test('no value (null / NaN / infinite) is 0x00', () {
      expect(enc(null), 0x00);
      expect(enc(double.nan), 0x00);
      expect(enc(double.infinity), 0x00);
    });
    test('never emits 0x01, the digital press, nor anything past 0x65', () {
      for (var i = 0; i <= 1000; i++) {
        final value = enc(i / 1000);
        expect(value, isNot(0x01));
        expect(value, lessThanOrEqualTo(0x65));
      }
    });
    test('message is [button-state, 0x1A, value]', () {
      expect(OpenBikeProtocolParser.encodeBrakeState(0x33), [0x01, 0x1A, 0x33]);
      expect(OpenBikeProtocolParser.encodeBrakeState(0x00), [0x01, 0x1A, 0x00]);
    });
  });

  group('who gets a strength', () {
    test('an app listing 0x1A does', () {
      expect(appWantsBrakeStrength(_app([0x01, 0x1A])), isTrue);
    });
    test('an app without 0x1A does not', () {
      expect(appWantsBrakeStrength(_app([0x01, 0x02, 0x1C])), isFalse);
    });
    test('"all buttons" (an empty list) keeps the plain press', () {
      final app = _app([]);
      expect(appWantsBrakeStrength(app), isFalse);
      expect(app.supportedButtons.map((b) => b.identifier), contains(0x1A));
    });
  });

  group('ObcBrakeBroadcaster', () {
    late _FakeSink sink;
    late bool allowed;
    const ride = 'ride';

    ObcBrakeBroadcaster build({List<BrakeSink>? sinks, Duration? refresh}) => ObcBrakeBroadcaster(
      sinks: () => sinks ?? [sink],
      isAllowed: () => allowed,
      refreshInterval: refresh,
    );

    setUp(() {
      sink = _FakeSink(_app([0x1A]));
      allowed = true;
    });

    test('a paddle at rest that never braked sends nothing', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 0);
        async.elapse(_step);
        expect(sink.sent, isEmpty);
        b.dispose();
      });
    });

    test('sends the strength, and 0x00 on release', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 0.5);
        async.elapse(_step);
        b.setBrake(ride, 1);
        async.elapse(_step);
        b.setBrake(ride, 0);
        async.elapse(_step);
        expect(sink.sent, [0x33, 0x65, 0x00]);
        b.dispose();
      });
    });

    test('only sends when the encoded value changes', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 0.5);
        async.elapse(_step);
        b.setBrake(ride, 0.502);
        async.elapse(_step);
        expect(sink.sent, [0x33]);
        b.dispose();
      });
    });

    test('two sources: the harder pull counts, never past 100 %', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake('left pod', 0.4);
        async.elapse(_step);
        b.setBrake('right pod', 0.8);
        async.elapse(_step);
        b.setBrake('left pod', 1);
        async.elapse(_step);
        b.setBrake('left pod', 0);
        async.elapse(_step);
        expect(sink.sent, [0x29, 0x51, 0x65, 0x51]);
        b.dispose();
      });
    });

    test('rate-limits to at most 30 a second and always sends the settled value', () {
      fakeAsync((async) {
        final b = build();
        sink.clock = () => async.elapsed;
        for (var i = 0; i < 1000; i++) {
          b.setBrake(ride, (i % 100) / 100);
          async.elapse(const Duration(milliseconds: 1));
        }
        b.setBrake(ride, 0.3);
        async.elapse(const Duration(seconds: 1));

        expect(sink.sent.length, lessThanOrEqualTo(31));
        expect(sink.sent.length, greaterThan(20));
        for (var i = 1; i < sink.sentAt.length; i++) {
          expect(sink.sentAt[i] - sink.sentAt[i - 1], greaterThanOrEqualTo(const Duration(milliseconds: 34)));
        }
        expect(sink.sent.last, 0x1F);
        b.dispose();
      });
    });

    test('a release inside the window goes out when the window closes', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 1);
        async.elapse(const Duration(milliseconds: 5));
        b.setBrake(ride, 0);
        async.elapse(const Duration(milliseconds: 5));
        expect(sink.sent, [0x65]);
        async.elapse(_step);
        expect(sink.sent, [0x65, 0x00]);
        b.dispose();
      });
    });

    test('a held value is not repeated: there is no heartbeat', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 1);
        async.elapse(const Duration(seconds: 5));
        expect(sink.sent, [0x65]);
        b.dispose();
      });
    });

    test('an app that does not list 0x1A gets nothing', () {
      fakeAsync((async) {
        sink = _FakeSink(_app([0x01, 0x02, 0x1C]));
        final b = build();
        expect(b.reachesAnApp, isFalse);
        b.setBrake(ride, 1);
        async.elapse(_step);
        b.setBrake(ride, 0);
        async.elapse(_step);
        expect(sink.sent, isEmpty);
        b.dispose();
      });
    });

    test('nothing goes to a transport that cannot send right now', () {
      fakeAsync((async) {
        final b = build();
        expect(b.reachesAnApp, isTrue);
        sink.connected = false;
        expect(b.reachesAnApp, isFalse);
        b.setBrake(ride, 1);
        async.elapse(_step);
        expect(sink.sent, isEmpty);
        b.dispose();
      });
    });

    test('the source going away releases the brake', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 1);
        async.elapse(_step);
        b.remove(ride);
        async.elapse(_step);
        expect(sink.sent, [0x65, 0x00]);
        b.dispose();
      });
    });

    test('once braking is no longer allowed the brake is released', () {
      fakeAsync((async) {
        final b = build();
        b.setBrake(ride, 1);
        async.elapse(_step);
        allowed = false;
        b.setBrake(ride, 0.5);
        async.elapse(_step);
        expect(sink.sent, [0x65, 0x00]);
        b.dispose();
      });
    });

    test('an app connecting later gets a held brake at once, a released one not', () {
      fakeAsync((async) {
        final late = _FakeSink(null);
        final b = build(sinks: [sink, late])..watchApps([sink, late]);
        b.setBrake(ride, 0.5);
        async.elapse(_step);
        expect(late.sent, isEmpty);
        late.connectedApp.value = _app([0x1A]);
        async.elapse(_step);
        expect(late.sent, [0x33]);

        b.setBrake(ride, 0);
        async.elapse(_step);
        final other = _FakeSink(null);
        b.watchApps([other]);
        other.connectedApp.value = _app([0x1A]);
        async.elapse(_step);
        expect(other.sent, isEmpty);
        b.dispose();
      });
    });
  });
}
