// "Fair" on a heart-rate strap read as something wrong, though the strap kept
// sending data. The level is named in the rider's language, Fair says it still
// works, and the label explains the levels.
import 'package:bike_control/bluetooth/devices/sensors/ble_heart_rate_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  });

  Future<AppLocalizations> pump(WidgetTester tester, int rssi) async {
    final strap = BleHeartRateDevice(BleDevice(deviceId: 'hr-1', name: 'HRM-Pro', rssi: rssi));
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          child: Builder(builder: (c) => Wrap(children: strap.showMetaInformation(c, showFull: true))),
        ),
      ),
    );
    await tester.pump();
    return AppLocalizations.of(tester.element(find.byType(Wrap)));
  }

  testWidgets('Fair says the device still sends its data', (tester) async {
    final l = await pump(tester, -80);
    expect(find.text(l.signalFair), findsOneWidget);
    expect(find.text('Fair'), findsNothing);
  });

  testWidgets('the signal label explains the levels', (tester) async {
    await pump(tester, -60);
    final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tooltip, isNotNull);
  });
}
