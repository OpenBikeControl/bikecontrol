import 'package:bike_control/bluetooth/devices/zwift/rouvy_mdns_emulator.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show ftmsEmulator;
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show screenshotMode;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart';
import 'package:prop/utils/network_address.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Rouvy takes its controller input from BikeControl's own endpoint only. With
/// Rouvy selected that is the endpoint to start, and the only one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final realInterfaces = AdvertisedAddressPicker.listInterfaces;

  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
  });

  setUp(() async {
    screenshotMode = false;
    debugHostPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(core.settings.prefs);
    core.actionHandler = StubActions();
    core.settings.setTrainerApp(Rouvy());
    core.settings.setZwiftMdnsEmulatorEnabled(true);
    AdvertisedAddressPicker.listInterfaces = () async => [];
  });

  tearDown(() {
    core.rouvyMdnsEmulator.isStarted.value = false;
    ftmsEmulator.composite.detach(core.zwiftMdnsEmulator.def);
    AdvertisedAddressPicker.listInterfaces = realInterfaces;
    debugHostPlatformOverride = null;
  });

  test('starting the methods again leaves the Zwift controller off the bridge', () async {
    core.rouvyMdnsEmulator.isStarted.value = true;

    core.logic.startEnabledConnectionMethod(userInitiated: true);
    await pumpEventQueue();

    expect(ftmsEmulator.composite.children, isNot(contains(core.zwiftMdnsEmulator.def)));
  });

  test('a start without a network does not count as started, so it is retried', () async {
    final emulator = RouvyMdnsEmulator();

    await expectLater(emulator.startServer(), throwsA(anything));

    expect(emulator.isStarted.value, isFalse);
  });

  test('a failed start does not take down one that superseded it', () async {
    final click = _FailsOnceClickEmulator();
    final emulator = RouvyMdnsEmulator(clickEmulator: click);

    final failing = expectLater(emulator.startServer(), throwsA(anything));
    await emulator.startServer();
    await failing;

    expect(click.stops, 0);
    expect(emulator.isStarted.value, isTrue);
  });
}

class _FailsOnceClickEmulator extends ClickEmulator {
  var _starts = 0;
  var stops = 0;

  @override
  Future<void> startServer(bool useIpV4, {required String? name}) async {
    final first = _starts++ == 0;
    isStarted.value = true;
    await Future<void>.delayed(Duration.zero);
    if (first) throw 'Could not find network interface';
  }

  @override
  Future<void> stop() async {
    stops++;
    isStarted.value = false;
  }
}
