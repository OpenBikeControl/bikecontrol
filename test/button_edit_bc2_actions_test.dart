import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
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

/// MyWhoosh on another device, taking BikeControl's buttons over Bluetooth as
/// a CYCPLUS BC2 shifter. The button editor listed none of the BC2's actions,
/// so a remote's buttons could not be set to shift at all; only the This
/// device extras were offered.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'bc2-actions-test-key',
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
    await core.settings.setLastTarget(Target.otherDevice);
    core.actionHandler = StubActions()..init(MyWhoosh());
    await AppLocalizations.load(const Locale('en'));
  });

  tearDown(() {
    debugHostPlatformOverride = null;
  });

  Future<void> pumpRemoteEditor(WidgetTester tester) async {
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
            device: HidDevice('C10'),
            keyPair: KeyPair(buttons: [ControllerButton('KEYCODE_VOLUME_UP')], physicalKey: null, logicalKey: null),
            keymap: MyWhoosh().keymap,
            trigger: ButtonTrigger.singleClick,
            onUpdate: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    debugDefaultTargetPlatformOverride = null;
  }

  Finder gearUp() => find.text(AppLocalizations.current.trainerActionGearUpErgUp);
  Finder gearDown() => find.text(AppLocalizations.current.trainerActionGearDownErgDown);

  testWidgets('BC2 on: shifting is offered under MyWhoosh', (tester) async {
    await core.settings.setBc2BleEnabled(true);
    await pumpRemoteEditor(tester);
    expect(gearUp(), findsOneWidget);
    expect(gearDown(), findsOneWidget);
  });

  testWidgets('BC2 off and nothing else on: no shifting offered', (tester) async {
    await core.settings.setBc2BleEnabled(false);
    await pumpRemoteEditor(tester);
    expect(gearUp(), findsNothing);
  });
}
