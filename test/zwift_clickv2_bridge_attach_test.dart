import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show ZwiftButtonPhase;
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/sensor_definition.dart';
import 'package:prop/emulators/definitions/zwift_click_definition.dart';
import 'package:prop/emulators/definitions/zwift_emulator_definition.dart';
import 'package:prop/prop.dart' show propPrefs;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickDefinition _clickDefinition() => ZwiftClickDefinition(
  services: const <BleService>[],
  device: BleDevice(deviceId: 'click-v2', name: 'Zwift Click'),
  data: ValueNotifier<String>(''),
  vendorMessage: null,
  isUnlocked: ValueNotifier<bool>(false),
  alreadyUnlocked: ValueNotifier<bool>(false),
  waiting: ValueNotifier<bool>(false),
  isStarted: ValueNotifier<bool>(true),
  connectionDate: DateTime(2026),
);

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
  });

  test('the Click definition rides on the bridge for Zwift, not for Rouvy', () {
    final click = ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'));

    core.settings.setTrainerApp(Zwift());
    expect(click.attachesClickDefToBridge, isTrue);

    core.settings.setTrainerApp(Rouvy());
    expect(click.attachesClickDefToBridge, isFalse);
  });

  test('switching apps takes the Click definition on and off the bridge composite', () {
    final click = ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'));
    final def = _clickDefinition();
    click.debugSetClickDef(def);
    addTearDown(() => ftmsEmulator.composite.detach(def));

    // Connected under Zwift: the definition sits on the shared composite.
    core.settings.setTrainerApp(Zwift());
    ftmsEmulator.composite.attach(def);

    // Zwift → Rouvy must take it off — the bridge advertises only its own
    // trainer services again.
    core.settings.setTrainerApp(Rouvy());
    click.onTrainerAppChanged();
    expect(ftmsEmulator.composite.children, isNot(contains(def)));

    // Rouvy → Zwift puts it back.
    core.settings.setTrainerApp(Zwift());
    click.onTrainerAppChanged();
    expect(ftmsEmulator.composite.children, contains(def));
  });

  // Wave 2 introduced the shared `hasNothingToServe` predicate (composite
  // children that are all SensorDefinition count as "nothing") specifically
  // so a lingering heart-rate-only definition can't ghost the bridge after
  // the last real definition leaves it — but shipped this call site with no
  // dedicated test. Without the fix, `disconnect()` would see a non-empty
  // composite (the SensorDefinition still riding along) and leave the bridge
  // advertising under the trainer's old name with nothing but a heart-rate
  // service on it.
  test('disconnecting the Click stops the shared bridge when only a lingering SensorDefinition is left', () async {
    UniversalBle.setInstance(FakeUniversalBlePlatform());
    final click = ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'));
    // Disconnected on purpose, while still connected: a dropped link would
    // keep the definition on the bridge for a while instead.
    click.isConnected = true;
    final clickDef = _clickDefinition();
    click.debugSetClickDef(clickDef);
    final sensorDef = SensorDefinition();

    ftmsEmulator.composite.attach(clickDef);
    ftmsEmulator.composite.attach(sensorDef);
    ftmsEmulator.isStarted.value = true;
    addTearDown(() {
      ftmsEmulator.composite.detach(clickDef);
      ftmsEmulator.composite.detach(sensorDef);
      ftmsEmulator.isStarted.value = false;
    });

    await click.disconnect();

    expect(ftmsEmulator.isStarted.value, isFalse);
    expect(ftmsEmulator.composite.children, isNot(contains(clickDef)));
  });

  test('once unlocked, the Click leaves the bridge so Zwift sees our Ride again', () async {
    core.settings.setTrainerApp(Zwift());
    final click = ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'));
    final def = _clickDefinition();
    click.debugSetClickDef(def);
    await ftmsEmulator.attachDefinition(def);
    addTearDown(() => ftmsEmulator.composite.detach(def));
    expect(ftmsEmulator.composite.children, contains(def));

    click.isUnlocked.value = true;
    expect(click.buttonState.value.phase, ZwiftButtonPhase.verifying);
    await Future<void>.delayed(Duration.zero);

    expect(ftmsEmulator.composite.children, isNot(contains(def)));
  });

  // Support chat 62e9c937: "Connect directly over Network" plus a Zwift
  // trainer bridge put two of our controllers on the bridge. The Click took
  // the place of one; the other kept the bridge looking the same, so it never
  // restarted and a Zwift that was already connected never unlocked the Click.
  test('the Click takes the place of every one of our controllers on the bridge', () async {
    core.settings.setTrainerApp(Zwift());
    final network = ZwiftEmulatorDefinition(
      device: BleDevice(deviceId: 'network', name: 'BikeControl'),
    );
    final bridge = ZwiftEmulatorDefinition(
      device: BleDevice(deviceId: 'bridge', name: 'BikeControl'),
    );
    final def = _clickDefinition();
    await ftmsEmulator.attachDefinition(network);
    await ftmsEmulator.attachDefinition(bridge);
    addTearDown(() {
      ftmsEmulator.composite.detach(def);
      ftmsEmulator.composite.detach(network);
      ftmsEmulator.composite.detach(bridge);
    });

    await ftmsEmulator.attachDefinition(def);
    expect(ftmsEmulator.composite.children.whereType<ZwiftEmulatorDefinition>(), isEmpty);

    await ftmsEmulator.detachDefinition(def);
    expect(ftmsEmulator.composite.children, containsAll([network, bridge]));
  });
}
