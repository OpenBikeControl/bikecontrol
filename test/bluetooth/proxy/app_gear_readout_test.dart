import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// Rouvy and Zwift show BikeControl's gear in their own gear readout: the
/// bridge reports it, and BikeControl keeps all the shifting.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await AppLocalizations.load(const Locale('en'));

  late ProxyDevice device;
  late FitnessBikeDefinition def;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    device = ProxyDevice(BleDevice(deviceId: 'x', name: 'Stages Bike 1234'));
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: const [],
      data: ValueNotifier<String>(''),
    );
    device.emulator.debugSetActiveDefinition(def);
    device.debugWireGears(def);
    await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
  });

  test('Rouvy and Zwift get the bridge\'s gear, other apps do not', () {
    core.settings.setTrainerApp(Rouvy());
    expect(def.reportGearToApp!(), isTrue);
    expect(def.gearIndexPageUnwrapped!(), isFalse, reason: 'Rouvy reads the gear page wrapped');

    core.settings.setTrainerApp(Zwift());
    expect(def.reportGearToApp!(), isTrue);
    expect(def.gearIndexPageUnwrapped!(), isTrue, reason: 'Zwift reads the gear page bare');

    core.settings.setTrainerApp(MyWhoosh());
    expect(def.reportGearToApp!(), isFalse);
  });

  test('in Zwift a shift moves the bridge\'s gear', () {
    core.settings.setTrainerApp(Zwift());
    final gear = def.currentGear.value;

    final up = device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.shiftUp);

    expect(up, isA<Ignored>());
    expect(def.currentGear.value, gear + 1);
  });

  test('in Zwift the virtual front derailleur shifts the bridge\'s chainring', () {
    core.settings.setTrainerApp(Zwift());
    def.setFrontShiftEnabled(true);

    device.handleTrainerAction(ZwiftButtons.shiftUpRight, InGameAction.frontShift);

    expect(def.frontRing.value, FrontRing.large);
  });
}
