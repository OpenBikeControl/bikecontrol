import 'dart:async';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show navigatorKey;
import 'package:bike_control/pages/proxy_device_details/live_metrics_section.dart';
import 'package:bike_control/services/sensors/fake_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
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

/// The "… sensor for comparison" rows — a second sensor recorded beside the
/// main one, never served. Harness copied from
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

  Finder segmentIn(String quantityName, String id) => find.descendant(
    of: find.byKey(Key('metric-card-$quantityName')),
    matching: find.byKey(Key('metric-card-source-option-$id')),
  );

  FakeSensorSource meter(String id, String name) =>
      FakeSensorSource(id: id, displayName: name, provides: {SensorQuantity.power, SensorQuantity.cadence});

  FakeSensorSource strap(String id, String name) =>
      FakeSensorSource(id: id, displayName: name, provides: {SensorQuantity.heartRate});

  void registered(FakeSensorSource source) {
    core.sensors.register(source);
    addTearDown(() {
      core.sensors.unregister(source.id);
      for (final q in SensorQuantity.values) {
        core.sensors.select(q, null);
      }
      for (final q in comparableQuantities) {
        core.sensors.selectCompare(q, null);
      }
    });
  }

  const powerRow = Key('metric-card-compare-power');

  testWidgets('no second power meter in reach: no comparison row', (tester) async {
    registered(meter('crank', 'Crank PM'));
    core.sensors.select(SensorQuantity.power, 'crank');
    await pump(tester);
    expect(find.byKey(powerRow), findsNothing);
  });

  testWidgets('a meter in reach but no main power chosen yet: no comparison row', (tester) async {
    registered(meter('pedals', 'ASSIOMA DUO'));
    await pump(tester);
    expect(find.byKey(powerRow), findsNothing);
  });

  testWidgets('a meter in reach beside the chosen main power can be recorded for comparison', (tester) async {
    registered(meter('crank', 'Crank PM')..emit(SensorQuantity.power, 240));
    final pm = meter('pedals', 'ASSIOMA DUO')..emit(SensorQuantity.power, 231);
    registered(pm);
    IAPManager.instance.setProForTesting(enabled: true);
    core.sensors.select(SensorQuantity.power, 'crank');

    await pump(tester);
    expect(find.byKey(powerRow), findsOneWidget);
    final l10n = AppLocalizations.of(tester.element(find.byKey(powerRow)));
    expect(find.descendant(of: find.byKey(powerRow), matching: find.text(l10n.sensorComparePower)), findsOneWidget);
    expect(segmentIn('compare-power', 'off'), findsOneWidget);

    await tester.ensureVisible(segmentIn('compare-power', 'pedals'));
    await tester.tap(segmentIn('compare-power', 'pedals'));
    await tester.pumpAndSettle();

    expect(core.sensors.compareSelection(SensorQuantity.power).value, 'pedals');
    expect(core.settings.getCompareSource(SensorQuantity.power), 'pedals');
    expect(core.sensors.selectionFor(SensorQuantity.power), 'crank');
    expect(find.descendant(of: find.byKey(powerRow), matching: find.text('231')), findsOneWidget);

    // Picked, the row stays after the main power goes back to nothing: it
    // can be turned off again.
    core.sensors.select(SensorQuantity.power, null);
    await pump(tester);
    expect(find.byKey(powerRow), findsOneWidget);

    await tester.ensureVisible(segmentIn('compare-power', 'off'));
    await tester.tap(segmentIn('compare-power', 'off'));
    await tester.pumpAndSettle();
    expect(core.sensors.compareSelection(SensorQuantity.power).value, isNull);
    expect(core.settings.getCompareSource(SensorQuantity.power), isNull);
    expect(find.byKey(powerRow), findsNothing);
  });

  testWidgets('the meter that is already the main power is not offered for comparison', (tester) async {
    final a = meter('crank', 'Crank PM');
    final b = meter('pedals', 'ASSIOMA DUO');
    registered(a);
    registered(b);
    core.sensors.select(SensorQuantity.power, 'crank');

    await pump(tester);
    expect(segmentIn('compare-power', 'pedals'), findsOneWidget);
    expect(segmentIn('compare-power', 'crank'), findsNothing);
  });

  testWidgets('heart rate: a second strap beside the chosen one gets its own row', (tester) async {
    registered(strap('chest', 'HRM-Pro')..emit(SensorQuantity.heartRate, 150));
    registered(strap('watch', 'Apple Watch')..emit(SensorQuantity.heartRate, 148));
    IAPManager.instance.setProForTesting(enabled: true);

    await pump(tester);
    expect(find.byKey(const Key('metric-card-compare-heartRate')), findsNothing, reason: 'no main strap yet');

    core.sensors.select(SensorQuantity.heartRate, 'chest');
    await pump(tester);
    expect(find.byKey(const Key('metric-card-compare-heartRate')), findsOneWidget);
    expect(find.byKey(powerRow), findsNothing);
    expect(segmentIn('compare-heartRate', 'watch'), findsOneWidget);
    expect(segmentIn('compare-heartRate', 'chest'), findsNothing);

    await tester.ensureVisible(segmentIn('compare-heartRate', 'watch'));
    await tester.tap(segmentIn('compare-heartRate', 'watch'));
    await tester.pumpAndSettle();
    expect(core.sensors.compareSelection(SensorQuantity.heartRate).value, 'watch');
    expect(core.sensors.compareValue(SensorQuantity.heartRate), 148);
    expect(core.sensors.resolved(SensorQuantity.heartRate).value, 150);
  });

  testWidgets('without Pro the pick is refused', (tester) async {
    registered(meter('crank', 'Crank PM'));
    registered(meter('pedals', 'ASSIOMA DUO'));
    core.sensors.select(SensorQuantity.power, 'crank');

    await pump(tester);
    await tester.ensureVisible(segmentIn('compare-power', 'pedals'));
    await tester.tap(segmentIn('compare-power', 'pedals'));
    await tester.pump();

    expect(core.sensors.compareSelection(SensorQuantity.power).value, isNull);
  });
  group('the trainer as the sensor for comparison', () {
    ProxyDevice kickr() => ProxyDevice(BleDevice(deviceId: 'kickr', name: 'Wahoo KICKR'));

    void trainerReports(int? watts) {
      core.sensors.trainerReading = (q) => q == SensorQuantity.power ? watts : null;
      core.sensors.trainerName = () => 'Wahoo KICKR';
      addTearDown(() {
        core.sensors.trainerReading = null;
        core.sensors.trainerName = null;
      });
    }

    testWidgets('trainer comparison updates without a change from the pedals', (tester) async {
      registered(meter('pedals', 'ASSIOMA DUO')..emit(SensorQuantity.power, 231));
      IAPManager.instance.setProForTesting(enabled: true);
      core.sensors.select(SensorQuantity.power, 'pedals');
      trainerReports(null);
      await pump(tester, device: kickr());
      expect(segmentIn('compare-power', 'trainer'), findsNothing);
      trainerReports(205);
      await tester.pump(const Duration(seconds: 1));
      await tester.ensureVisible(segmentIn('compare-power', 'trainer'));
      await tester.tap(segmentIn('compare-power', 'trainer'));
      await tester.pumpAndSettle();
      trainerReports(207);
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.descendant(of: find.byKey(powerRow), matching: find.textContaining('207', findRichText: true)),
        findsWidgets,
      );
    });

    testWidgets('pedals as the main power offer the trainer for comparison', (tester) async {
      registered(meter('pedals', 'ASSIOMA DUO')..emit(SensorQuantity.power, 231));
      trainerReports(205);
      IAPManager.instance.setProForTesting(enabled: true);
      core.sensors.select(SensorQuantity.power, 'pedals');

      await pump(tester, device: kickr());
      expect(find.byKey(powerRow), findsOneWidget);
      expect(segmentIn('compare-power', 'trainer'), findsOneWidget);

      await tester.ensureVisible(segmentIn('compare-power', 'trainer'));
      await tester.tap(segmentIn('compare-power', 'trainer'));
      await tester.pumpAndSettle();

      expect(core.sensors.compareSelection(SensorQuantity.power).value, 'trainer');
      expect(core.settings.getCompareSource(SensorQuantity.power), 'trainer');
      expect(core.sensors.compareValue(SensorQuantity.power), 205);
      expect(core.sensors.selectionFor(SensorQuantity.power), 'pedals');
    });

    testWidgets('a trainer that sends no heart rate is not offered for heart rate', (tester) async {
      registered(strap('chest', 'HRM-Pro')..emit(SensorQuantity.heartRate, 150));
      trainerReports(205);
      core.sensors.select(SensorQuantity.heartRate, 'chest');

      await pump(tester, device: kickr());
      expect(segmentIn('compare-heartRate', 'trainer'), findsNothing);
    });

    testWidgets('picking the compared pedals as main power swaps them with the trainer', (tester) async {
      registered(meter('pedals', 'ASSIOMA DUO')..emit(SensorQuantity.power, 231));
      trainerReports(205);
      IAPManager.instance.setProForTesting(enabled: true);
      core.sensors.selectCompare(SensorQuantity.power, 'pedals');

      await pump(tester, device: kickr());
      await tester.ensureVisible(segmentIn('power', 'pedals'));
      await tester.tap(segmentIn('power', 'pedals'));
      await tester.pumpAndSettle();

      expect(core.sensors.selectionFor(SensorQuantity.power), 'pedals');
      expect(core.sensors.compareSelection(SensorQuantity.power).value, 'trainer');
      expect(core.settings.getCompareSource(SensorQuantity.power), 'trainer');
      expect(core.sensors.compareValue(SensorQuantity.power), 205);
    });
  });
}
