import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

/// The "Set ERG target" button: jumps straight to the watts stored with the
/// mapping, e.g. 400 W for a sprint and 150 W to come back.
Future<void> main() async {
  await AppLocalizations.load(const Locale('en'));

  late ProxyDevice device;
  late FitnessBikeDefinition def;
  final button = ZwiftButtons.shiftDownLeft;
  ActionResult press(int? watts) => device.handleTrainerAction(button, InGameAction.ergSetTarget, value: watts);

  setUp(() {
    core.actionHandler = StubActions();
    device = ProxyDevice(BleDevice(deviceId: 'x', name: 'KICKR'));
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    device.emulator.debugSetActiveDefinition(def);
  });

  test('from SIM it enters ERG at the preset', () {
    def.setTargetGear(5);
    expect(def.trainerMode.value, isNot(TrainerMode.ergMode));

    final result = press(400);

    expect(result, isA<Success>());
    expect(result.message, AppLocalizations.current.trainerErgTarget(400));
    expect(result.button, isNotNull);
    expect(def.trainerMode.value, TrainerMode.ergMode);
    expect(def.ergTargetPower.value, 400);
    expect(def.isManualErg, isTrue);
  });

  test('in manual ERG it jumps to the preset and back', () {
    def.setManualErgPower(150);

    press(400);
    expect(def.ergTargetPower.value, 400);

    press(150);
    expect(def.ergTargetPower.value, 150);
  });

  test('a preset above 500 W is kept; only the 2000 W ceiling caps it', () {
    def.setManualErgPower(150);
    expect(press(900), isA<Success>());
    expect(def.ergTargetPower.value, 900);
    press(2400);
    expect(def.ergTargetPower.value, ErgPowerStepping.maxManualW);
  });

  group('% FTP preset', () {
    ActionResult pressPct(int? pct) => device.handleTrainerAction(button, InGameAction.ergSetTargetPct, value: pct);
    tearDown(() => ErgPowerStepping.ftpWatts = () => null);

    test('sets the share of the FTP in watts and says both', () {
      ErgPowerStepping.ftpWatts = () => 250;
      def.setTargetGear(5);
      final result = pressPct(90);
      expect(result, isA<Success>());
      expect(def.trainerMode.value, TrainerMode.ergMode);
      expect(def.ergTargetPower.value, 225);
      expect(result.message, contains('90 %'));
      expect(result.message, contains('225 W'));
    });

    test('without an FTP it changes nothing and says why', () {
      def.setTargetGear(5);
      final result = pressPct(90);
      expect(result, isA<Ignored>());
      expect(def.trainerMode.value, isNot(TrainerMode.ergMode));
    });

    test('shows as Set ERG target with its percent', () {
      final pair = KeyPair(
        buttons: [button],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.ergSetTargetPct,
        inGameActionValue: 90,
      );
      final restored = KeyPair.decode(pair.encode());
      expect(restored?.inGameAction, InGameAction.ergSetTargetPct);
      expect(restored?.inGameActionValue, 90);
    });
  });

  test('a mapping without watts changes nothing', () {
    def.setTargetGear(5);
    final result = press(null);
    expect(result, isA<Ignored>());
    expect(def.trainerMode.value, isNot(TrainerMode.ergMode));
    expect(def.ergTargetPower.value, isNull);
  });

  test('while the trainer app commands ERG the preset leaves its target alone', () {
    // The app's own FTMS target (manual: false), e.g. a Zwift workout.
    def.setManualErgPower(220, manual: false);

    final result = press(400);

    expect(result, isA<Ignored>());
    expect(result.message, AppLocalizations.current.trainerErgTargetGameControlled);
    expect(def.ergTargetPower.value, 220);
    expect(def.isManualErg, isFalse);
  });

  test('the watts survive saving and loading the mapping', () {
    final pair = KeyPair(
      buttons: [button],
      physicalKey: null,
      logicalKey: null,
      inGameAction: InGameAction.ergSetTarget,
      inGameActionValue: 400,
    );
    final restored = KeyPair.decode(pair.encode());
    expect(restored?.inGameAction, InGameAction.ergSetTarget);
    expect(restored?.inGameActionValue, 400);
  });
}
