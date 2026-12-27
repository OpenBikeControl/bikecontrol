import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/models/remembered_device.dart';
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/actions/base_actions.dart' show StubActions;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// A rider whose gears change through BikeControl's own link to the trainer
/// set up a media remote while the trainer was off. The picker then listed no
/// gear actions at all, only a few Pro extras: shifting was only offered
/// while the trainer was connected at that very moment.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'known-trainer-actions-test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  setUp(() async {
    debugHostPlatformOverride = TargetPlatform.android;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.settings.setTrainerApp(MyWhoosh());
    // MyWhoosh on another screen; no app connection method switched on.
    await core.settings.setLastTarget(Target.otherDevice);
    core.actionHandler = StubActions()..init(MyWhoosh());
    await AppLocalizations.load(const Locale('en'));
  });

  tearDown(() {
    core.connection.devices.removeWhere((d) => d is ProxyDevice);
    core.connection.rememberedTrainer = null;
    debugHostPlatformOverride = null;
  });

  Future<void> pumpMediaRemoteEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        locale: const Locale('en'),
        theme: ThemeData(colorScheme: ColorSchemes.lightSlate, radius: 0.7),
        home: Align(
          alignment: Alignment.topLeft,
          child: ButtonEditPage(
            device: HidDevice('Bluetooth Media Remote', uniqueId: 'HID Device'),
            keyPair: KeyPair(buttons: [ControllerButton('volumeUp')], physicalKey: null, logicalKey: null),
            keymap: MyWhoosh().keymap,
            trigger: ButtonTrigger.singleClick,
            onUpdate: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    // The framework checks this one before tearDown runs.
    debugDefaultTargetPlatformOverride = null;
  }

  Finder gearUp() => find.text(AppLocalizations.current.trainerActionGearUpErgUp);

  testWidgets('a trainer found this session but off right now still offers shifting', (tester) async {
    core.connection.devices.add(ProxyDevice(BleDevice(name: 'KICKR CORE', deviceId: 'known-trainer')));
    await pumpMediaRemoteEditor(tester);
    expect(gearUp(), findsOneWidget);
  });

  testWidgets('a trainer remembered from an earlier session still offers shifting', (tester) async {
    core.connection.rememberedTrainer = RememberedDevice(
      deviceId: 'remembered-trainer',
      name: 'KICKR CORE',
      kind: RememberedDeviceKind.trainer,
      lastConnected: DateTime(2026, 12, 1),
    );
    await pumpMediaRemoteEditor(tester);
    expect(gearUp(), findsOneWidget);
  });

  testWidgets('no trainer known at all: no trainer actions', (tester) async {
    await pumpMediaRemoteEditor(tester);
    expect(gearUp(), findsNothing);
  });
}
