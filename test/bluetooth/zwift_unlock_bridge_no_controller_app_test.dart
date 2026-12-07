import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/fulgaz.dart';
import 'package:bike_control/utils/keymap/apps/kinomap.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/zwift_click_definition.dart';
import 'package:prop/emulators/transporter/bluetooth_transporter.dart';
import 'package:prop/prop.dart' show propPrefs;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftRide _rideV2() => ZwiftRide(BleDevice(deviceId: 'ride-v2', name: 'Zwift Ride'))..firmwareVersion = '1.3.0';

ZwiftClickDefinition _clickDefinition() => ZwiftClickDefinition(
  services: const <BleService>[],
  device: BleDevice(deviceId: 'ride-v2', name: 'Zwift Ride'),
  data: ValueNotifier<String>(''),
  vendorMessage: null,
  isUnlocked: ValueNotifier<bool>(false),
  alreadyUnlocked: ValueNotifier<bool>(false),
  waiting: ValueNotifier<bool>(false),
  isStarted: ValueNotifier<bool>(false),
  connectionDate: DateTime(2026),
);

/// Support chat e80d85b7: Kinomap on an iPad, BikeControl on an iPhone
/// bridging a KICKR CORE over Bluetooth, and a locked Zwift Ride V2
/// connected two seconds after the trainer. The Ride's definition joined the
/// bridge, whose advertisement grew from FTMS alone to FTMS + Wahoo + Zwift
/// UUIDs — no room left for the name. The "KICKR CORE 74A9 - BikeControl"
/// entry showed up in nRF Connect for a moment and vanished, and Kinomap,
/// which reads no controller at all, never listed the bridge.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(core.settings.prefs);
    core.actionHandler = StubActions();
    zwiftUnlockInProgress.value = false;
  });

  tearDown(() => zwiftUnlockInProgress.value = false);

  test('the controller costs the bridge its advertised name', () {
    // Why it must stay off: FTMS alone leaves room for the name, FTMS plus
    // the controller's UUIDs leaves none.
    const name = 'KICKR CORE 74A9 - BikeControl';
    final withController = ['1826', ..._clickDefinition().advertiseServiceUUIDs.map((u) => u.replaceAll('0x', ''))];
    expect(BluetoothTransporter.fitAdvertisedLocalName(['1826'], name), isNotNull);
    expect(BluetoothTransporter.fitAdvertisedLocalName(withController.toSet().toList(), name), isNull);
  });

  test('a Ride V2 stays off the bridge for apps that read no controller input', () {
    final ride = _rideV2();
    expect(ride.usesZwiftUnlock, isTrue);

    core.settings.setTrainerApp(Kinomap());
    expect(ride.attachesClickDefToBridge, isFalse);

    core.settings.setTrainerApp(FulGaz());
    expect(ride.attachesClickDefToBridge, isFalse);

    // Apps that take controller input keep it there, as before.
    core.settings.setTrainerApp(MyWhoosh());
    expect(ride.attachesClickDefToBridge, isTrue);
  });

  test('switching to Kinomap takes a locked Ride V2 off the bridge', () {
    final ride = _rideV2();
    final def = _clickDefinition();
    ride.debugSetClickDef(def);
    addTearDown(() => ftmsEmulator.composite.detach(def));

    core.settings.setTrainerApp(MyWhoosh());
    ftmsEmulator.composite.attach(def);

    core.settings.setTrainerApp(Kinomap());
    ride.onTrainerAppChanged();
    expect(ftmsEmulator.composite.children, isNot(contains(def)));
  });

  test('while it is unlocked through Zwift the Ride V2 rides on the Kinomap bridge, and leaves after', () async {
    core.settings.setTrainerApp(Kinomap());
    final ride = _rideV2();
    final def = _clickDefinition();
    ride.debugSetClickDef(def);
    addTearDown(() => ftmsEmulator.composite.detach(def));
    expect(ftmsEmulator.composite.children, isNot(contains(def)));

    await setZwiftUnlockInProgress(true);
    expect(ride.attachesClickDefToBridge, isTrue);
    expect(ftmsEmulator.composite.children, contains(def));

    await setZwiftUnlockInProgress(false);
    expect(ftmsEmulator.composite.children, isNot(contains(def)));
  });

  test('Rouvy never takes the controller on the bridge, not even during an unlock', () async {
    core.settings.setTrainerApp(Rouvy());
    final ride = _rideV2();
    await setZwiftUnlockInProgress(true);
    expect(ride.attachesClickDefToBridge, isFalse);
  });
}
