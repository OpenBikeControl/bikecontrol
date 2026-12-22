// OpenBikeControl 0x1C Look Around: the value's encoding, who gets it, and
// how the broadcaster paces it.
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/utils/keymap/action_groups.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSink implements LookAroundSink {
  _FakeSink(AppInfo? app) : connectedApp = ValueNotifier(app);

  @override
  final ValueNotifier<AppInfo?> connectedApp;

  bool connected = true;

  @override
  bool get canSendLookAround => connected && connectedApp.value != null;

  final List<int> sent = [];

  /// When set, each send is stamped with the (fake) time it went out.
  Duration Function()? clock;
  final List<Duration> sentAt = [];

  @override
  Future<void> sendLookAround(int value) async {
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
  group('encodeLookAround (−1 fully left .. +1 fully right)', () {
    int enc(double? x) => OpenBikeProtocolParser.encodeLookAround(x);

    test('straight ahead is 0x80', () {
      expect(enc(0), 0x80);
      expect(enc(-0.0), 0x80);
    });
    test('the ends of the range are 0x02 and 0xFE', () {
      expect(enc(-1), 0x02);
      expect(enc(1), 0xFE);
    });
    test('protocol examples', () {
      expect(enc(0.5), 0xBF);
      expect(enc(-0.5), 0x41);
    });
    test('0x80 + round(126 × x)', () {
      expect(enc(1 / 126), 0x81);
      expect(enc(-1 / 126), 0x7F);
      expect(enc(0.25), 0x80 + 32); // 31.5 rounds away from zero
      expect(enc(-0.25), 0x80 - 32);
      expect(enc(0.003), 0x80);
    });
    test('beyond ±1 clamps', () {
      expect(enc(2), 0xFE);
      expect(enc(1.004), 0xFE);
      expect(enc(-2), 0x02);
      expect(enc(-1000), 0x02);
    });
    test('no value (null / NaN / infinite) is 0x00', () {
      expect(enc(null), 0x00);
      expect(enc(double.nan), 0x00);
      expect(enc(double.infinity), 0x00);
    });
    test('never emits the reserved 0x01 or 0xFF', () {
      for (var x = -1.5; x <= 1.5; x += 0.001) {
        expect(enc(x), isNot(anyOf(0x01, 0xFF)), reason: '$x');
      }
    });
    test('message is [button-state, 0x1C, value]', () {
      expect(OpenBikeProtocolParser.encodeLookAroundState(0xBF), [0x01, 0x1C, 0xBF]);
      expect(OpenBikeProtocolParser.encodeLookAroundState(0x80), [0x01, 0x1C, 0x80]);
    });
  });

  group('lookAmount', () {
    test('one paddle is its own signed travel', () {
      expect(lookAmount([0]), 0);
      expect(lookAmount([-1]), -1);
      expect(lookAmount([1]), 1);
      expect(lookAmount([-0.25]), -0.25);
    });
    test('several paddles add up', () {
      expect(lookAmount([]), 0);
      expect(lookAmount([-0.25, 0.75]), 0.5);
      expect(lookAmount([-1, 1]), 0);
    });
    test('stays within −1..+1', () {
      expect(lookAmount([1, 1]), 1);
      expect(lookAmount([-1, -0.5]), -1);
    });
  });

  group('the Look Around action', () {
    test('an app listing 0x1C offers it', () {
      final app = _app([0x12, 0x13, 0x1C]);
      expect(app.supportsLookAround, isTrue);
      expect(app.supportedActions, contains(InGameAction.lookAround));
      expect(app.supportedButtons.map((b) => b.identifier), contains(0x1C));
    });
    test('an app without 0x1C does not', () {
      final app = _app([0x12, 0x13, 0x1B]);
      expect(app.supportsLookAround, isFalse);
      expect(app.supportedActions, isNot(contains(InGameAction.lookAround)));
    });
    test('"all buttons" (an empty list) does not opt into it', () {
      final app = _app(const []);
      expect(app.supportsLookAround, isFalse);
      expect(app.supportedActions, isNot(contains(InGameAction.lookAround)));
    });
    test('0x1C is a value, not one of the pressable buttons', () {
      expect(OpenBikeProtocolParser.BUTTON_NAMES, isNot(contains(0x1C)));
      expect(OpenBikeProtocolParser.appButton(0x1C)?.action, InGameAction.lookAround);
      // Received from a controller it is skipped, like 0x1B.
      expect(OpenBikeProtocolParser.parseButtonState(Uint8List.fromList([0x01, 0x1C, 0xBF])), isEmpty);
    });
    test('sits with the view actions and has a name', () {
      expect(ActionGroup.of(InGameAction.lookAround), ActionGroup.view);
      expect(InGameAction.lookAround.englishTitle, 'Look Around');
      expect(InGameAction.lookAround.requiresHold, isFalse);
    });
  });

  group('ObcLookAroundBroadcaster', () {
    late _FakeSink sink;
    late bool allowed;
    const ride = 'ride';

    ObcLookAroundBroadcaster build({List<LookAroundSink>? sinks, Duration? refresh}) => ObcLookAroundBroadcaster(
      sinks: () => sinks ?? [sink],
      isAllowed: () => allowed,
      refreshInterval: refresh,
    );

    setUp(() {
      sink = _FakeSink(_app([0x1C]));
      allowed = true;
    });

    test('sends nothing until a source reports, then where it looks', () {
      fakeAsync((async) {
        final b = build();
        async.elapse(_step);
        expect(sink.sent, isEmpty);

        b.setLook(ride, 0);
        async.elapse(_step);
        expect(sink.sent, [0x80]);
        b.dispose();
      });
    });

    test('one source looks both ways: left is negative, right positive', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, -1);
        async.elapse(_step);
        b.setLook(ride, 0.5);
        async.elapse(_step);
        b.setLook(ride, -0.5);
        async.elapse(_step);
        b.setLook(ride, 0);
        async.elapse(_step);
        expect(sink.sent, [0x02, 0xBF, 0x41, 0x80]);
        b.dispose();
      });
    });

    test('an amount beyond full travel, or none, is kept in range', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 3);
        async.elapse(_step);
        b.setLook(ride, -3);
        async.elapse(_step);
        b.setLook(ride, double.nan);
        async.elapse(_step);
        expect(sink.sent, [0xFE, 0x02, 0x80]);
        b.dispose();
      });
    });

    test('two sources add up to one amount, within ±1', () {
      fakeAsync((async) {
        final b = build();
        b.setLook('left pod', -1);
        async.elapse(_step);
        b.setLook('right pod', 0.5);
        async.elapse(_step);
        b.setLook('left pod', 0);
        async.elapse(_step);
        expect(sink.sent, [0x02, 0x41, 0xBF]);
        b.setLook('left pod', 1);
        async.elapse(_step);
        expect(sink.sent.last, 0xFE, reason: '1 + 0.5 stops at fully right');
        b.dispose();
      });
    });

    test('a released paddle sends 0x80', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 1);
        async.elapse(_step);
        b.setLook(ride, 0);
        async.elapse(_step);
        expect(sink.sent, [0xFE, 0x80]);
        b.dispose();
      });
    });

    test('only sends when the encoded value changes', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 0.5);
        async.elapse(_step);
        b.setLook(ride, 0.501);
        async.elapse(_step);
        b.setLook(ride, 0.5);
        async.elapse(_step);
        expect(sink.sent, [0xBF]);
        b.dispose();
      });
    });

    test('rate-limits to at most 30 a second and always sends the settled value', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 0);
        async.elapse(const Duration(seconds: 1));
        sink.sent.clear();
        sink.clock = () => async.elapsed;

        // 1 kHz of changing travel for one second.
        for (var i = 0; i < 1000; i++) {
          b.setLook(ride, (i % 100) / 100);
          async.elapse(const Duration(milliseconds: 1));
        }
        b.setLook(ride, -0.3);
        async.elapse(const Duration(seconds: 1));

        final start = sink.sentAt.first;
        final inFirstSecond = sink.sentAt.where((t) => t - start < const Duration(seconds: 1)).length;
        expect(inFirstSecond, lessThanOrEqualTo(30));
        expect(inFirstSecond, greaterThan(20), reason: 'it should still follow the paddle');
        for (var i = 1; i < sink.sentAt.length; i++) {
          expect(sink.sentAt[i] - sink.sentAt[i - 1], greaterThanOrEqualTo(b.minInterval));
        }
        expect(sink.sent.last, OpenBikeProtocolParser.encodeLookAround(-0.3));
        b.dispose();
      });
    });

    test('a change inside the window goes out when the window closes', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 1);
        async.elapse(const Duration(milliseconds: 5));
        b.setLook(ride, 0.5);
        async.elapse(const Duration(milliseconds: 5));
        b.setLook(ride, 0);
        expect(sink.sent, [0xFE]);
        async.elapse(b.minInterval);
        expect(sink.sent, [0xFE, 0x80], reason: 'the release must not get stuck behind the rate limit');
        b.dispose();
      });
    });

    test('a held, off-centre value is repeated, a centred one is not', () {
      fakeAsync((async) {
        final b = build(refresh: const Duration(milliseconds: 100));
        sink.clock = () => async.elapsed;
        b.setLook(ride, 1);
        async.elapse(const Duration(milliseconds: 350));
        expect(sink.sent, [0xFE, 0xFE, 0xFE, 0xFE]);
        expect(sink.sentAt.map((t) => t.inMilliseconds), [0, 100, 200, 300]);

        b.setLook(ride, 0);
        async.elapse(const Duration(seconds: 1));
        expect(sink.sent, [0xFE, 0xFE, 0xFE, 0xFE, 0x80]);
        b.dispose();
      });
    });

    test('repeating never breaks the rate limit', () {
      fakeAsync((async) {
        final b = build(refresh: const Duration(milliseconds: 100));
        sink.clock = () => async.elapsed;
        for (var i = 0; i < 2000; i++) {
          // Mostly held still, moved now and then.
          b.setLook(ride, i % 97 == 0 ? 0.4 : 0.8);
          async.elapse(const Duration(milliseconds: 1));
        }
        for (var i = 1; i < sink.sentAt.length; i++) {
          expect(sink.sentAt[i] - sink.sentAt[i - 1], greaterThanOrEqualTo(b.minInterval));
        }
        b.dispose();
      });
    });

    test('an app that does not list 0x1C gets nothing', () {
      fakeAsync((async) {
        final listed = _FakeSink(_app([0x12, 0x13, 0x1C]));
        final notListed = _FakeSink(_app([0x12, 0x13, 0x18, 0x19, 0x1B]));
        final allButtons = _FakeSink(_app(const []));
        final noAppInfo = _FakeSink(null);
        final b = build(sinks: [listed, notListed, allButtons, noAppInfo], refresh: const Duration(milliseconds: 100));
        b.setLook(ride, -1);
        async.elapse(const Duration(milliseconds: 250));
        b.setLook(ride, 0);
        async.elapse(_step);
        b.remove(ride);
        async.elapse(_step);

        expect(listed.sent, [0x02, 0x02, 0x02, 0x80, 0x00]);
        expect(notListed.sent, isEmpty);
        expect(allButtons.sent, isEmpty);
        expect(noAppInfo.sent, isEmpty);
        b.dispose();
      });
    });

    test('nothing goes to a transport that cannot send right now', () {
      fakeAsync((async) {
        final b = build();
        sink.connected = false;
        b.setLook(ride, 1);
        async.elapse(_step);
        expect(sink.sent, isEmpty);
        b.dispose();
      });
    });

    test('the last source going away sends 0x00', () {
      fakeAsync((async) {
        final b = build();
        b.setLook('left pod', -1);
        b.setLook('right pod', 0);
        async.elapse(_step);
        b.remove('left pod');
        async.elapse(_step);
        expect(sink.sent, [0x02, 0x80], reason: 'the other pod still looks straight ahead');
        b.remove('right pod');
        async.elapse(_step);
        expect(sink.sent, [0x02, 0x80, 0x00]);
        b.dispose();
      });
    });

    test('a source that never reported has nothing to take back', () {
      fakeAsync((async) {
        final b = build();
        b.remove(ride);
        async.elapse(_step);
        expect(sink.sent, isEmpty);
        b.dispose();
      });
    });

    test('once looking is no longer allowed the view is given back', () {
      fakeAsync((async) {
        final b = build();
        b.setLook(ride, 1);
        async.elapse(_step);
        allowed = false;
        b.setLook(ride, 0.5);
        async.elapse(_step);
        expect(sink.sent, [0xFE, 0x00]);
        b.dispose();
      });
    });

    test('an app connecting later gets the current value at once', () {
      fakeAsync((async) {
        sink.connectedApp.value = null;
        final b = build()..watchApps([sink]);
        b.setLook(ride, 0.5);
        async.elapse(_step);
        expect(sink.sent, isEmpty);

        sink.connectedApp.value = _app([0x1C]);
        expect(sink.sent, [0xBF]);

        sink.connectedApp.value = _app([0x12]);
        expect(sink.sent, [0xBF], reason: 'an app that does not list it gets nothing on connect either');
        b.dispose();
      });
    });
  });
}
