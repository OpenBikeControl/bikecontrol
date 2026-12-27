// The Zwift Ride V2 screens: its unlock section (no Click V2 unlock modes, a
// way to support), the unlock page, and the one-time explainer.
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/unlock.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/rouvy.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/widgets/unlock_toggle.dart';
import 'package:bike_control/widgets/zwift_ride_v2_unlock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftRide _rideV2() => ZwiftRide(BleDevice(deviceId: 'ride-v2', name: 'Zwift Ride'))
  ..firmwareVersion = '1.3.0'
  ..isConnected = true;

ZwiftClickV2 _clickV2() => ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'))..isConnected = true;

const _supportLine = ValueKey('ride-v2-support-line');

Widget _host(Widget Function(BuildContext context) builder) => ShadcnApp(
  localizationsDelegates: const [AppLocalizations.delegate],
  supportedLocales: const [Locale('en')],
  home: Scaffold(
    child: SingleChildScrollView(
      child: SizedBox(width: 400, child: Builder(builder: builder)),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.actionHandler = StubActions();
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(core.settings.prefs);
    await AppLocalizations.load(const Locale('en'));
    await initializeDateFormatting();
  });

  group('device card', () {
    testWidgets('a Ride V2 shows its unlock state and the support line, without the unlock-mode toggle', (
      tester,
    ) async {
      final ride = _rideV2();
      ride.buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.locked);
      await tester.pumpWidget(_host((context) => Column(children: ride.showAdditionalInformation(context))));
      await tester.pump();

      expect(find.byType(ZwiftRideV2UnlockSection), findsOneWidget);
      expect(find.byType(UnlockToggle), findsNothing);
      expect(find.byKey(_supportLine), findsOneWidget);
      expect(find.text(AppLocalizations.current.rideControllerLocked), findsOneWidget);
      expect(find.text(AppLocalizations.current.unlock_modeRestart), findsNothing);
      final unlock = find.text(AppLocalizations.current.unlock_unlockNow);
      final guide = find.text(AppLocalizations.current.zwiftUnlockGuide);
      expect(tester.getBottomLeft(unlock).dy, lessThan(tester.getTopLeft(guide).dy));
      expect(find.text(AppLocalizations.current.unlock_modeZwiftDescription), findsNothing);
    });

    testWidgets('a previous unlock gives no deadline on a new connection', (tester) async {
      final ride = _rideV2();
      propPrefs.setZwiftClickV2LastUnlock('ride-v2', DateTime.now(), keyPrefix: ride.unlockKeyPrefix);
      await tester.pumpWidget(_host((context) => Column(children: ride.showAdditionalInformation(context))));
      await tester.pump();

      expect(find.textContaining('until'), findsNothing);
      expect(find.text(AppLocalizations.current.zwiftStatusChecking), findsOneWidget);
    });

    // Zwift and Rouvy unlock it themselves, so there is no unlock action —
    // riders searched the card for one and found nothing.
    for (final app in [Zwift(), Rouvy()]) {
      testWidgets('with ${app.name}: says the app unlocks it', (tester) async {
        core.settings.setTrainerApp(app);
        await core.settings.setZwiftMdnsEmulatorEnabled(true);
        addTearDown(() => core.settings.setTrainerApp(MyWhoosh()));
        final ride = _rideV2();
        await tester.pumpWidget(_host((context) => Column(children: ride.showAdditionalInformation(context))));
        await tester.pump();

        expect(find.text(AppLocalizations.current.rideV2TrainerAppUnlocks(app.name)), findsOneWidget);
        expect(find.byType(ZwiftRideV2UnlockSection), findsNothing);
        expect(find.text(AppLocalizations.current.zwiftStatusChecking), findsOneWidget);
        expect(find.text(AppLocalizations.current.unlock_unlockNow), findsNothing);
      });
    }

    testWidgets('a Ride V1 shows no unlock section at all', (tester) async {
      final ride = _rideV2()..firmwareVersion = '1.2.0';
      await tester.pumpWidget(_host((context) => Column(children: ride.showAdditionalInformation(context))));
      await tester.pump();

      expect(find.byType(ZwiftRideV2UnlockSection), findsNothing);
      expect(find.byKey(_supportLine), findsNothing);
    });

    testWidgets('a Click V2 keeps its unlock-mode toggle and gets no support line', (tester) async {
      final click = _clickV2();
      click.buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.locked);
      await tester.pumpWidget(_host((context) => Column(children: click.showAdditionalInformation(context))));
      await tester.pump();

      expect(find.byType(UnlockToggle), findsOneWidget);
      expect(find.byKey(_supportLine), findsNothing);
      expect(find.text(AppLocalizations.current.rideControllerLocked), findsOneWidget);
    });
  });

  group('unlock page', () {
    setUp(() {
      // Already running, so the page does not start a real server.
      ftmsEmulator.isStarted.value = true;
    });
    tearDown(() {
      ftmsEmulator.isStarted.value = false;
    });

    Future<void> pumpUnlockPage(WidgetTester tester, ZwiftUnlock device) async {
      await tester.pumpWidget(_host((context) => UnlockPage(device: device)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('a Ride V2 offers the support line', (tester) async {
      await pumpUnlockPage(tester, _rideV2());
      expect(find.byKey(_supportLine), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a Click V2 does not', (tester) async {
      await pumpUnlockPage(tester, _clickV2());
      expect(find.byKey(_supportLine), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a Ride V2 with its Zwift service hidden starts on the manual Ride V2 steps', (tester) async {
      final ride = _rideV2();
      await ride.handleServices(const <BleService>[]);
      expect(ride.unlockServiceHidden, isTrue);
      await pumpUnlockPage(tester, ride);
      expect(zwiftUnlockInProgress.value, isFalse);
      expect(find.text(AppLocalizations.current.zwiftStatusHidden), findsOneWidget);
      expect(find.text(AppLocalizations.current.rideControllerLocked), findsNothing);
      expect(find.text(AppLocalizations.current.zwiftPairTrainerFirst('Zwift Ride V2')), findsOneWidget);
      expect(find.text(AppLocalizations.current.zwiftPairTrainerFirst('Zwift Click V2')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a Click can switch from pairing to direct connection instructions', (tester) async {
      await pumpUnlockPage(tester, _clickV2());
      final l = AppLocalizations.current;
      await tester.tap(find.text(l.unlock_unlockManually));
      await tester.pumpAndSettle();
      expect(find.text(l.zwiftPairTrainerFirst('Zwift Click V2')), findsOneWidget);
      expect(find.text(l.zwiftReturnToBikeControl), findsOneWidget);
      expect(find.text(l.zwiftCheckAfterReturn), findsOneWidget);
      expect(find.text(l.unlock_openZwift), findsNothing);
      expect(find.byKey(_supportLine), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    group('names the entry Zwift actually lists', () {
      tearDown(() => ftmsEmulator.deviceName = null);

      testWidgets('with a trainer bridged, the entry carries the trainer name', (tester) async {
        ftmsEmulator.deviceName = () => 'KICKR CORE 7234';
        await pumpUnlockPage(tester, _clickV2());
        expect(find.textContaining('"KICKR CORE 7234 - BikeControl"'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('follows the advertised name when the bridge (re)starts while open', (tester) async {
        await pumpUnlockPage(tester, _clickV2());
        expect(find.textContaining('"BikeControl"'), findsOneWidget);

        // The bridge restarts with a trainer attached (as the page itself or
        // the trainer connection would do), which renames its entry.
        ftmsEmulator.isStarted.value = false;
        ftmsEmulator.deviceName = () => 'KICKR CORE 7234';
        ftmsEmulator.isStarted.value = true;
        await tester.pump();
        expect(find.textContaining('"KICKR CORE 7234 - BikeControl"'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      group('with a trainer bridged for another trainer app', () {
        setUp(() {
          core.settings.setTrainerApp(MyWhoosh());
          final trainer = ProxyDevice(BleDevice(deviceId: 'trainer', name: 'KICKR CORE 54AF'))
            ..setRetrofitMode(RetrofitMode.wifi);
          ftmsEmulator.deviceName = () => 'KICKR CORE 54AF';
          ftmsEmulator.advertisementNameOverride = trainer.bridgeAdvertisementName;
        });
        tearDown(() {
          ftmsEmulator.advertisementNameOverride = null;
          zwiftUnlockInProgress.value = false;
        });

        testWidgets('names the entry the bridge advertises during the unlock', (tester) async {
          await pumpUnlockPage(tester, _rideV2());
          expect(zwiftUnlockInProgress.value, isTrue);
          expect(find.textContaining('"BikeControl 54AF"'), findsOneWidget);
          expect(find.textContaining('KICKR CORE 54AF - BikeControl'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        });

        testWidgets('the bridge gets its usual name back once the page closes', (tester) async {
          await pumpUnlockPage(tester, _rideV2());
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          expect(zwiftUnlockInProgress.value, isFalse);
          expect(ftmsEmulator.advertisementName, 'KICKR CORE 54AF - BikeControl');
        });
      });
    });
  });

  group('one-time explainer', () {
    testWidgets('shows once for the first connected Ride V2, never again', (tester) async {
      final ride = _rideV2();
      final shown = <bool>[];
      await tester.pumpWidget(
        _host(
          (context) => Button.primary(
            onPressed: () async => shown.add(await maybeShowZwiftRideV2Explainer(context, [ride])),
            child: const Text('go'),
          ),
        ),
      );

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(ZwiftRideV2ExplainerPage), findsOneWidget);
      expect(find.byKey(_supportLine), findsOneWidget);
      expect(core.settings.getRideV2ExplainerShown(), isTrue);

      await tester.tap(find.byKey(const ValueKey('ride-v2-explainer-got-it')));
      await tester.pumpAndSettle();
      expect(find.byType(ZwiftRideV2ExplainerPage), findsNothing);
      expect(shown, [true]);

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(ZwiftRideV2ExplainerPage), findsNothing);
      expect(shown, [true, false]);
    });

    testWidgets('does not show for a Ride V1 or a Click V2', (tester) async {
      bool? shown;
      final v1 = _rideV2()..firmwareVersion = '1.2.0';
      await tester.pumpWidget(
        _host(
          (context) => Button.primary(
            onPressed: () async => shown = await maybeShowZwiftRideV2Explainer(context, [v1, _clickV2()]),
            child: const Text('go'),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(shown, isFalse);
      expect(core.settings.getRideV2ExplainerShown(), isFalse);
    });

    for (final app in [Zwift(), Rouvy()]) {
      testWidgets('does not show when ${app.name} unlocks it', (tester) async {
        core.settings.setTrainerApp(app);
        // Rouvy unlocks it over BikeControl's network controller endpoint.
        await core.settings.setZwiftMdnsEmulatorEnabled(true);
        bool? shown;
        final ride = _rideV2();
        await tester.pumpWidget(
          _host(
            (context) => Button.primary(
              onPressed: () async => shown = await maybeShowZwiftRideV2Explainer(context, [ride]),
              child: const Text('go'),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(shown, isFalse);
        expect(find.byType(ZwiftRideV2ExplainerPage), findsNothing);
        // Kept for a later switch to an app that does not unlock it.
        expect(core.settings.getRideV2ExplainerShown(), isFalse);
      });
    }
  });
}
