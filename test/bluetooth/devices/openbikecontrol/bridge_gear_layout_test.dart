import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';

import '../../../helpers/live_trainer.dart';

class _FakeSink implements GearStateSink {
  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(
    OpenBikeProtocolParser.parseAppInfo(
      Uint8List.fromList([
        OpenBikeProtocolParser.MSG_TYPE_APP_INFO,
        0x01,
        3,
        ...'tpv'.codeUnits,
        1,
        ...'1'.codeUnits,
        2,
        0x01,
        0x02,
      ]),
    ),
  );

  @override
  bool get canSendGearState => true;

  final List<List<int>> sent = [];

  @override
  Future<void> sendGearState(Uint8List message) async => sent.add(message.toList());
}

// What the app should show follows the bridged trainer: its gear counted from
// the middle of however many it has.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  core.actionHandler = StubActions();

  test('after a gear-count change the app follows the gear counted from the new middle', () async {
    final live = attachLiveTrainer(register: false);
    final def = live.definition;
    final gear = BridgeGearPosition(proxies: () => [live.proxy])..watchDevices(const Stream.empty());
    final sink = _FakeSink();
    var saved = 0;
    final mirror = ObcShiftMirror(
      sinks: () => [sink],
      position: gear,
      neutralGear: () => gear.neutralGear,
      load: () => saved,
      save: (g) => saved = g,
      mirrorsTo: (_) => true,
      pressGap: Duration.zero,
    );
    addTearDown(() {
      mirror.dispose();
      gear.dispose();
    });
    def.setTargetGear(20);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(saved, 8);

    def.setMaxGear(12);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(def.currentGear.value, 12);
    expect(saved, 6);
  });

  test('app shifts pause in ERG', () async {
    final live = attachLiveTrainer(register: false);
    final gear = BridgeGearPosition(proxies: () => [live.proxy])..watchDevices(const Stream.empty());
    addTearDown(gear.dispose);
    expect(gear.appShiftsPaused.value, isFalse);
    live.definition.setManualErgPower(150);
    expect(gear.appShiftsPaused.value, isTrue);
    live.definition.exitErgMode();
    expect(gear.appShiftsPaused.value, isFalse);
  });

  test('riding the trainer\'s own gears, its gear changes reach the app as presses', () async {
    final live = attachLiveTrainer(register: false);
    final def = live.definition..useTrainerOwnGears = (() => true);
    final gear = BridgeGearPosition(proxies: () => [live.proxy])..watchDevices(const Stream.empty());
    final sink = _FakeSink();
    var saved = 0;
    final mirror = ObcShiftMirror(
      sinks: () => [sink],
      position: gear,
      neutralGear: () => gear.neutralGear,
      load: () => saved,
      save: (g) => saved = g,
      mirrorsTo: (_) => true,
      pressGap: Duration.zero,
    );
    addTearDown(() {
      mirror.dispose();
      gear.dispose();
    });
    def.reportTrainerOwnGear(const TrainerOwnGear(gear: 0, min: -20, max: 15, label: '0'));
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(gear.value!.flat, 21, reason: 'gear 0 at the 8 % interval is the 21st of 36');
    sink.sent.clear();

    def.reportTrainerOwnGear(const TrainerOwnGear(gear: 2, min: -20, max: 15, label: '+2'));
    await Future<void>.delayed(const Duration(milliseconds: 1));
    expect(gear.value!.flat, 23);
    expect(sink.sent, hasLength(4), reason: 'two gears up: two presses and their releases');
  });
}
