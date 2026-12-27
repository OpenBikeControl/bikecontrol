// A pushed page tells the help assistant which screen it is and what it shows.
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, installLoggerErrorListener;
import 'package:bike_control/pages/proxy_device_details.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/utils/shared.dart' show Logger;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final l = await AppLocalizations.load(const Locale('en'));

  setUpAll(() {
    installLoggerErrorListener();
    Logger.onRecordError = (message, error, _) => debugPrint('recordError($message): $error');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.helpAssistantAvailability.available.value = true;
  });

  testWidgets('the trainer page: the assistant button in its header, and its state as the screen', (tester) async {
    final device = ProxyDevice(BleDevice(deviceId: 'x', name: 'Wahoo KICKR'));
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: ProxyDeviceDetailsPage(device: device),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('assistant-button')), findsOneWidget);
    final screen = core.assistantScreens.snapshot();
    expect(screen?.id, AssistantScreenId.trainerDetails);
    expect(screen?.entryPoint, 'screen_trainer_details');
    expect(screen?.name, l.smartTrainer);
    expect(screen?.details.first, 'Wahoo KICKR: not connected');

    await tester.pumpWidget(const SizedBox());
    expect(core.assistantScreens.snapshot(), isNull, reason: 'gone with the page');
  });
}
