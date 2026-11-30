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
  late ObcShiftMirror mirror;

  setUp(() {
    position = ValueNotifier(const ObcGearPosition(flat: 12));
    tpv = _FakeSink(_app('trainingpeaks-virtual', [0x01, 0x02, 0x03]));
    other = _FakeSink(_app('some-app', [0x01, 0x02, 0x03]));
    mirror = ObcShiftMirror(
      sinks: () => [tpv, other],
      position: position,
      mirrorsTo: (app) => app.appId == 'trainingpeaks-virtual',
      pressGap: Duration.zero,
    );
  });

  tearDown(() => mirror.dispose());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 1));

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

  test('losing the gear source and getting it back sends nothing', () async {
    position.value = null;
    await settle();
    position.value = const ObcGearPosition(flat: 18);
    await settle();
    expect(tpv.sent, isEmpty);
    position.value = const ObcGearPosition(flat: 17);
    await settle();
    expect(tpv.sent, _down);
  });

  test('a sink that cannot send right now is skipped', () async {
    tpv.connected = false;
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
  });

  test('presses stay in order across quick shifts', () async {
    position.value = const ObcGearPosition(flat: 13);
    position.value = const ObcGearPosition(flat: 12);
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, [..._up, ..._down, ..._up]);
  });

  test('after dispose nothing is sent', () async {
    mirror.dispose();
    position.value = const ObcGearPosition(flat: 13);
    await settle();
    expect(tpv.sent, isEmpty);
  });
}
