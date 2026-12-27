import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSink implements GearStateSink {
  _FakeSink(AppInfo? app) : connectedApp = ValueNotifier(app);

  @override
  final ValueNotifier<AppInfo?> connectedApp;

  bool connected = true;

  @override
  bool get canSendGearState => connected && connectedApp.value != null;

  final List<List<int>> sent = [];

  @override
  Future<void> sendGearState(Uint8List message) async => sent.add(message.toList());
}

AppInfo _app(String id, List<int> ids) => OpenBikeProtocolParser.parseAppInfo(
  Uint8List.fromList([
    OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
    0x01,
    id.length,
    ...id.codeUnits,
    1,
    ...'1'.codeUnits,
    ids.length,
    ...ids,
  ]),
);

const _up = [
  [0x01, 0x01, 0x01],
  [0x01, 0x01, 0x00],
];
const _down = [
  [0x01, 0x02, 0x01],
  [0x01, 0x02, 0x00],
];

void main() {
  late ValueNotifier<ObcGearPosition?> position;
  late _FakeSink tpv;
  late _FakeSink other;
  late ValueNotifier<bool> pedalling;
  late ValueNotifier<bool> paused;
  late int neutral;
  late int saved;
  late ObcShiftMirror mirror;

  ObcShiftMirror build() => ObcShiftMirror(
    sinks: () => [tpv, other],
    position: position,
    mirrorsTo: (app) => app.appId == 'trainingpeaks-virtual',
    neutralGear: () => neutral,
    pedalling: pedalling,
    paused: paused,
    load: () => saved,
    save: (gear) => saved = gear,
    pressGap: Duration.zero,
  );

  setUp(() {
    position = ValueNotifier(const ObcGearPosition(flat: 12));
    pedalling = ValueNotifier(true);
    paused = ValueNotifier(false);
    neutral = 12;
    saved = 0;
    tpv = _FakeSink(_app('trainingpeaks-virtual', [0x01, 0x02, 0x03]));
    other = _FakeSink(_app('some-app', [0x01, 0x02, 0x03]));
    mirror = build();
  });

  tearDown(() => mirror.dispose());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 1));

  test('an app connecting mid-ride catches up without waiting for another gear change', () async {
    tpv.connectedApp.value = null;
    mirror.watchApps([tpv]);
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
    tpv.connectedApp.value = _app('trainingpeaks-virtual', [1, 2]);
    await settle();
    expect(tpv.sent, _up);
  });

  test('nothing goes out for the gear the bridge starts in', () async {
    await settle();
    expect(tpv.sent, isEmpty);
  });

  test('a shift up goes to the app as one Shift Up press and release', () async {
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, _up);
  });

  test('a shift down goes out as Shift Down', () async {
    position.value = const ObcGearPosition(flat: 11);
    await settle();
    expect(tpv.sent, _down);
  });

  test('a jump of several gears goes out as that many presses', () async {
    position.value = const ObcGearPosition(flat: 15);
    await settle();
    expect(tpv.sent, [..._up, ..._up, ..._up]);
  });

  test('only apps it mirrors to get presses', () async {
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(other.sent, isEmpty);
  });

  test('an app that did not list the shift ids gets nothing', () async {
    tpv.connectedApp.value = _app('trainingpeaks-virtual', [0x03]);
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
  });

  test('a sink that cannot send right now is skipped', () async {
    tpv.connected = false;
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
  });

  test('quick shifts end up in the right gear', () async {
    position.value = const ObcGearPosition(flat: 13);
    position.value = const ObcGearPosition(flat: 12);
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, _up);
    expect(saved, 1);
  });

  test('after dispose nothing is sent', () async {
    mirror.dispose();
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
  });

  group('front derailleur', () {
    setUp(() => position.value = const ObcGearPosition(flat: 7, chainring: 1, cassette: 7));

    test('a front shift sends no presses: the app follows the rear sprocket', () async {
      await settle();
      tpv.sent.clear();
      position.value = const ObcGearPosition(flat: 19, chainring: 2, cassette: 7);
      await settle();
      expect(tpv.sent, isEmpty);
      position.value = const ObcGearPosition(flat: 7, chainring: 1, cassette: 7);
      await settle();
      expect(tpv.sent, isEmpty);
    });

    test('a rear shift on the big ring is one press', () async {
      position.value = const ObcGearPosition(flat: 19, chainring: 2, cassette: 7);
      await settle();
      tpv.sent.clear();
      position.value = const ObcGearPosition(flat: 20, chainring: 2, cassette: 8);
      await settle();
      expect(tpv.sent, _up);
    });
  });

  group('staying in step', () {
    // The rider's report: TPV keeps the gear a ride ended in, BikeControl
    // starts its next one in the middle.
    test('after a BikeControl restart the app is shifted back to the gear BikeControl is in', () async {
      position.value = const ObcGearPosition(flat: 15);
      await settle();
      mirror.dispose();
      tpv.sent.clear();
      position.value = const ObcGearPosition(flat: 12);
      mirror = build();
      await settle();
      expect(tpv.sent, [..._down, ..._down, ..._down]);
      expect(saved, 0);
    });

    test('waits for the rider to pedal after the app connects', () async {
      mirror.dispose();
      saved = 3;
      pedalling.value = false;
      mirror = build();
      await settle();
      expect(tpv.sent, isEmpty);
      pedalling.value = true;
      await settle();
      expect(tpv.sent, [..._down, ..._down, ..._down]);
    });

    test('once riding, a shift while coasting goes out at once', () async {
      position.value = const ObcGearPosition(flat: 13);
      await settle();
      pedalling.value = false;
      position.value = const ObcGearPosition(flat: 14);
      await settle();
      expect(tpv.sent, [..._up, ..._up]);
    });

    test('an app that connects again waits for pedalling again', () async {
      position.value = const ObcGearPosition(flat: 13);
      await settle();
      tpv.sent.clear();
      pedalling.value = false;
      tpv.connectedApp.value = _app('trainingpeaks-virtual', [0x01, 0x02, 0x03]);
      position.value = const ObcGearPosition(flat: 14);
      await settle();
      expect(tpv.sent, isEmpty);
      pedalling.value = true;
      await settle();
      expect(tpv.sent, _up);
    });

    test('a trainer that drops and comes back mid-gear sends nothing until it is pedalled', () async {
      position.value = const ObcGearPosition(flat: 15);
      await settle();
      tpv.sent.clear();
      position.value = null;
      pedalling.value = false;
      // A rebuilt trainer starts in its middle gear before it gets its own back.
      position.value = const ObcGearPosition(flat: 12);
      await settle();
      position.value = const ObcGearPosition(flat: 15);
      pedalling.value = true;
      await settle();
      expect(tpv.sent, isEmpty);
    });

    test('below the app\'s lowest gear nothing is sent, and coming back up stays in step', () async {
      position.value = const ObcGearPosition(flat: 1);
      await settle();
      expect(saved, ObcShiftMirror.minAppGear);
      expect(tpv.sent, hasLength(12));
      tpv.sent.clear();
      position.value = const ObcGearPosition(flat: 6);
      await settle();
      expect(tpv.sent, isEmpty);
      position.value = const ObcGearPosition(flat: 12);
      await settle();
      expect(saved, 0);
    });

    test('paused, shifts wait; they go out once it resumes', () async {
      paused.value = true;
      position.value = const ObcGearPosition(flat: 14);
      await settle();
      expect(tpv.sent, isEmpty);
      paused.value = false;
      await settle();
      expect(tpv.sent, [..._up, ..._up]);
    });

    test('shifts made while the app could not be reached catch up once it can', () async {
      tpv.connected = false;
      position.value = const ObcGearPosition(flat: 14);
      await settle();
      expect(tpv.sent, isEmpty);
      tpv.connected = true;
      position.value = const ObcGearPosition(flat: 15);
      await settle();
      expect(tpv.sent, [..._up, ..._up, ..._up]);
    });

    test('a new gear count sends nothing while the gear stays in the middle', () async {
      position.value = const ObcGearPosition(flat: 6);
      neutral = 6;
      await settle();
      expect(tpv.sent, isEmpty);
    });
  });
}
