import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show ZwiftButtonPhase, ZwiftButtonState;
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/widgets/zwift_button_status.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/bk_status_dot.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

ZwiftClickV2 _clickV2() => ZwiftClickV2(BleDevice(deviceId: 'click-v2', name: 'Zwift Click'))..isConnected = true;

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

  testWidgets('on a narrow screen the status and countdown wrap in every language', (tester) async {
    final click = _clickV2();
    for (final locale in AppLocalizations.delegate.supportedLocales) {
      final l = await AppLocalizations.load(locale);
      click.buttonState.value = ZwiftButtonState(
        ZwiftButtonPhase.expiring,
        deadline: DateTime.now().add(const Duration(minutes: 2)),
      );
      await tester.pumpWidget(
        ShadcnApp(
          locale: locale,
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Scaffold(
            child: SingleChildScrollView(
              child: Center(
                child: MediaQuery(
                  data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
                  child: SizedBox(width: 256, child: ZwiftButtonStatus(device: click)),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(l.zwiftButtonsActive), findsOneWidget);
      // The deadline runs on the real clock: a slow run already shows 01:59.
      final mayLock = RegExp('^${RegExp.escape(l.zwiftMayLockIn('@@')).replaceFirst('@@', r'0[12]:\d\d')}\$');
      expect(find.byWidgetPredicate((w) => w is Text && mayLock.hasMatch(w.data ?? '')), findsOneWidget);
      expect(find.text(l.unlock_unlockNow), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a locked controller shows a danger status dot and a pill "Unlock now", no nested box', (tester) async {
    final click = _clickV2();
    click.buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.locked);
    await tester.pumpWidget(_host((context) => Column(children: click.showAdditionalInformation(context))));
    await tester.pump();

    expect(find.byType(Warning), findsNothing);
    final dot = tester.widget<BkStatusDot>(find.byType(BkStatusDot));
    expect(dot.label, AppLocalizations.current.rideControllerLocked);
    expect(dot.tone, BkStatusTone.danger);
    expect(
      find.ancestor(of: find.text(AppLocalizations.current.unlock_unlockNow), matching: find.byType(BkPillButton)),
      findsOneWidget,
    );
    final unlockNow = tester.getSize(
      find.ancestor(of: find.text(AppLocalizations.current.unlock_unlockNow), matching: find.byType(BkPillButton)),
    );
    expect(unlockNow.height, greaterThanOrEqualTo(48));
  });

  testWidgets('live status distinguishes a check, a possible lock, and no data', (tester) async {
    final l = AppLocalizations.current;
    final click = _clickV2();
    await tester.pumpWidget(_host((context) => Column(children: click.showAdditionalInformation(context))));
    await tester.pump();
    expect(find.text(l.zwiftStatusChecking), findsOneWidget);
    click.buttonState.value = ZwiftButtonState(
      ZwiftButtonPhase.active,
      deadline: DateTime.now().add(const Duration(seconds: 75)),
    );
    await tester.pump();
    expect(find.text(l.zwiftCheckIn('01:15')), findsOneWidget);
    final statusText = find.descendant(of: find.byType(ZwiftButtonStatus), matching: find.byType(Text));
    expect(tester.widgetList<Text>(statusText).map((text) => text.data), [
      l.zwiftButtonsActive,
      l.zwiftCheckIn('01:15'),
    ]);
    expect(tester.widget<BkStatusDot>(find.byType(BkStatusDot)).tone, BkStatusTone.success);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(l.zwiftCheckIn('01:13')), findsOneWidget);
    click.buttonState.value = ZwiftButtonState(
      ZwiftButtonPhase.expiring,
      deadline: DateTime.now().add(const Duration(seconds: 35)),
    );
    await tester.pump();
    expect(tester.widgetList<Text>(statusText).map((text) => text.data), [
      l.zwiftButtonsActive,
      l.zwiftMayLockIn('00:35'),
      l.unlock_unlockNow,
    ]);
    expect(tester.widget<BkStatusDot>(find.byType(BkStatusDot)).tone, BkStatusTone.warning);
    click.buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.unavailable);
    await tester.pump();
    expect(find.text(l.zwiftStatusUnknown), findsOneWidget);
    expect(find.text(l.zwiftNoSignal), findsOneWidget);
    expect(find.text(l.unlock_unlockNow), findsNothing);
    expect(find.text(l.rideControllerLocked), findsNothing);
  });
}
