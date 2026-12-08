import 'dart:async';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_heart_rate_device.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_power_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart' show ftmsEmulator;
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show navigatorKey;
import 'package:bike_control/pages/proxy_device_details/live_metrics_section.dart';
import 'package:bike_control/pages/proxy_device_details/metric_card.dart';
import 'package:bike_control/services/sensors/ble_sensor_source.dart';
import 'package:bike_control/services/sensors/broadcast_controller.dart';
import 'package:bike_control/services/sensors/fake_health_kit_channel.dart';
import 'package:bike_control/services/sensors/fake_sensor_source.dart';
import 'package:bike_control/services/sensors/health_kit_channel.dart';
import 'package:bike_control/services/sensors/health_kit_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// No-op local-notifications backend — `Connection._connect` posts a
/// "connected" notification on success, and the plugin's static platform
/// instance is only set by real plugin registration. Mirrors
/// `test/integration/harness/test_env.dart`'s own fake (and the deleted
/// `sensor_source_picker_test.dart`'s, which this file's connect-ordering
/// tests are ported from).
class _FakeLocalNotificationsPlatform extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> show({required int id, String? title, String? body, String? payload}) async {}

  @override
  Future<void> cancel({required int id}) async {}

  @override
  Future<void> cancelAll() async {}
}

/// The comparison-power row under POWER — a second power meter recorded
/// beside the main power, never served. Harness copied from
/// live_metrics_section_test.dart.
///
/// The signals grid: decoupled from `ProxyDevice` (standalone mode) and, per
/// the Claude Design system spec (and direct author feedback that a picker
/// sheet was the wrong shape), the app's ONE sensor surface — each of the
/// power/heart/cadence tiles lists its sources INLINE as a segmented control,
/// no dropdown, no sheet. Mounts the REAL `core.sensors` — the same singleton
/// `Connection` registers into — so this proves the section reacts to the
/// actual hub, not a double. Every test that touches it cleans up via
/// `addTearDown` so later tests start from a clean selection/registration.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'live-metrics-section-test-anon-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.connection.devices.clear();
    FlutterLocalNotificationsPlatform.instance = _FakeLocalNotificationsPlatform();
    IAPManager.instance.setProForTesting(enabled: false);
  });

  tearDown(() {
    // NOT `core.connection.stop()` here: most tests in this file never set a
    // fake `UniversalBle` instance, and `stop()` calls
    // `getBluetoothAvailabilityState()`, which throws with no platform
    // channel to answer it. The tests that DO drive a real (dis)connect
    // through `Connection` call `stop()` themselves, inside the test body —
    // see their own comment on why it has to happen there.
    core.connection.devices.clear();
    IAPManager.instance.setProForTesting(enabled: false);
    // Belt-and-braces reset — the serve-gating tests below assign their own
    // `BroadcastController` and clear it via their own `addTearDown`, but a
    // stray one left behind by a failing test must not leak `isOn: true`
    // (or any other state) into a later, unrelated test's "not served"
    // assumptions.
    core.connection.broadcast = null;
  });

  Future<void> pump(WidgetTester tester, {ProxyDevice? device, bool hideWhenDeviceHasNoMetrics = false}) async {
    await tester.pumpWidget(
      ShadcnApp(
        // Wired to the app's real navigatorKey — `buildToast` reads
        // navigatorKey.currentContext, and the Apple Health denied-toast
        // group below needs it to render (see
        // proxy_device_details_feedback_test.dart's identical setup).
        navigatorKey: navigatorKey,
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          child: LiveMetricsSection(device: device, hideWhenDeviceHasNoMetrics: hideWhenDeviceHasNoMetrics),
        ),
      ),
    );
    await tester.pump();
  }

  /// Forces `core.connection.isBridgeRunning` true for exactly one test —
  /// Task 5 gates `_select`'s `authorize`/`connect` calls on "would this
  /// source be served" (`isBridgeRunning || broadcast.isOn`), so every test
  /// below that drives a real connect through a tap now needs ONE of the two
  /// to be true. Flipping the shared `ftmsEmulator` global's `isStarted`
  /// directly is the cheapest stand-in for "a trainer is bridged" — standing
  /// up the whole FTMS composite is out of scope for these tests. Always
  /// paired with a teardown reset so it cannot leak into a later test (this
  /// global lives for the whole test process, not per-widget).
  void bridgeOn() {
    ftmsEmulator.isStarted.value = true;
    addTearDown(() => ftmsEmulator.isStarted.value = false);
  }

  Finder segmentIn(String quantityName, String id) => find.descendant(
    of: find.byKey(Key('metric-card-$quantityName')),
    matching: find.byKey(Key('metric-card-source-option-$id')),
  );

  FakeSensorSource meter(String id, String name) =>
      FakeSensorSource(id: id, displayName: name, provides: {SensorQuantity.power, SensorQuantity.cadence});

  void registered(FakeSensorSource source) {
    core.sensors.register(source);
    addTearDown(() {
      core.sensors.unregister(source.id);
      core.sensors.select(SensorQuantity.power, null);
      core.sensors.selectComparePower(null);
    });
  }

  testWidgets('no power meter in reach: no comparison row', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('metric-card-comparePower')), findsNothing);
  });

  testWidgets('a connected power meter can be recorded for comparison; the main power stays the trainer', (
    tester,
  ) async {
    final pm = meter('pedals', 'ASSIOMA DUO')..emit(SensorQuantity.power, 231);
    registered(pm);
    IAPManager.instance.setProForTesting(enabled: true);

    await pump(tester);
    expect(find.byKey(const Key('metric-card-comparePower')), findsOneWidget);
    expect(segmentIn('comparePower', 'off'), findsOneWidget);

    await tester.ensureVisible(segmentIn('comparePower', 'pedals'));
    await tester.tap(segmentIn('comparePower', 'pedals'));
    await tester.pumpAndSettle();

    expect(core.sensors.comparePowerSelection.value, 'pedals');
    expect(core.settings.getComparePowerSource(), 'pedals');
    expect(core.sensors.selectionFor(SensorQuantity.power), isNull);
    expect(
      find.descendant(of: find.byKey(const Key('metric-card-comparePower')), matching: find.text('231')),
      findsOneWidget,
    );

    await tester.ensureVisible(segmentIn('comparePower', 'off'));
    await tester.tap(segmentIn('comparePower', 'off'));
    await tester.pumpAndSettle();
    expect(core.sensors.comparePowerSelection.value, isNull);
    expect(core.settings.getComparePowerSource(), isNull);
  });

  testWidgets('the meter that is already the main power is not offered for comparison', (tester) async {
    final a = meter('crank', 'Crank PM');
    final b = meter('pedals', 'ASSIOMA DUO');
    registered(a);
    registered(b);
    core.sensors.select(SensorQuantity.power, 'crank');

    await pump(tester);
    expect(segmentIn('comparePower', 'pedals'), findsOneWidget);
    expect(segmentIn('comparePower', 'crank'), findsNothing);
  });

  testWidgets('without Pro the pick is refused', (tester) async {
    registered(meter('pedals', 'ASSIOMA DUO'));

    await pump(tester);
    await tester.ensureVisible(segmentIn('comparePower', 'pedals'));
    await tester.tap(segmentIn('comparePower', 'pedals'));
    await tester.pump();

    expect(core.sensors.comparePowerSelection.value, isNull);
  });
}
