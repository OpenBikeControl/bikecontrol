// Plan & account: one pushed page that opens on the rider's next step (go
// Pro, bring Pro to this device, sign in), then the account, the registered
// devices, purchases and help as grouped rows.
import 'dart:convert';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, screenshotMode;
import 'package:bike_control/models/device_limit_reached_error.dart';
import 'package:bike_control/models/subscription_term.dart';
import 'package:bike_control/models/user_device.dart';
import 'package:bike_control/pages/paywall.dart' show Paywall;
import 'package:bike_control/pages/plan/plan_account_page.dart';
import 'package:bike_control/pages/subscriptions/email_login_form.dart';
import 'package:bike_control/services/email_otp_auth_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/plan_format.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
import 'package:bike_control/widgets/ui/pro_badge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sign_in_button/sign_in_button.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/page_column.dart';
import '../../widget_snapshot.dart';

class _FakeEmailOtpAuth implements EmailOtpAuth {
  final List<String> sentTo = [];
  Object? verifyError;

  @override
  Future<void> sendCode(String email) async => sentTo.add(email);

  @override
  Future<void> verifyCode({required String email, required String code}) async {
    if (verifyError != null) throw verifyError!;
  }

  @override
  Future<void> signInWithPassword({required String email, required String password}) async {}
}

class _NoHttp extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream.value(utf8.encode('{}')), 404, headers: const {'content-type': 'application/json'});
}

class _MemoryStorage extends GotrueAsyncStorage {
  final _store = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _store[key];

  @override
  Future<void> setItem({required String key, required String value}) async => _store[key] = value;

  @override
  Future<void> removeItem({required String key}) async => _store.remove(key);
}

Map<String, dynamic> _session({required String provider, String email = 'anna.radler@example.com'}) => {
  'access_token': 'token',
  'token_type': 'bearer',
  'expires_in': 3600,
  'refresh_token': 'refresh',
  'user': {
    'id': 'user-id',
    'aud': 'authenticated',
    'created_at': '2026-08-24T00:00:00Z',
    'app_metadata': {'provider': provider},
    'user_metadata': <String, dynamic>{},
    'is_anonymous': false,
    'email': email,
    'identities': [
      {
        'id': 'identity',
        'user_id': 'user-id',
        'identity_id': 'identity',
        'identity_data': <String, dynamic>{},
        'provider': provider,
        'created_at': '2026-08-24T00:00:00Z',
        'last_sign_in_at': '2026-08-24T00:00:00Z',
        'updated_at': '2026-08-24T00:00:00Z',
      },
    ],
  },
};

UserDevice _device(String id, String platform, {String? name, DateTime? lastSeen, DateTime? revokedAt}) => UserDevice(
  id: 'row-$id',
  userId: 'user-id',
  platform: platform,
  deviceId: id,
  deviceName: name,
  appVersion: '7.1.0',
  lastSeenAt: lastSeen ?? DateTime(2026, 10, 2),
  createdAt: DateTime(2026, 1, 1),
  revokedAt: revokedAt,
);

Future<void> main() async {
  await ensureSnapshotHarness();
  late SupabaseClient client;
  late AppLocalizations l;

  setUpAll(() async {
    l = await AppLocalizations.load(const Locale('en'));
  });

  setUp(() {
    client = SupabaseClient(
      'https://example.test',
      'anon',
      httpClient: _NoHttp(),
      authOptions: AuthClientOptions(autoRefreshToken: false, pkceAsyncStorage: _MemoryStorage()),
    );
    IAPManager.instance.setProForTesting(enabled: false);
    IAPManager.instance.isPurchased.value = true;
    IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.appStore;
    IAPManager.instance.setSubscriptionTermForTesting(null);
  });

  tearDown(() {
    client.dispose();
    IAPManager.instance.setProForTesting(enabled: false);
    IAPManager.instance.isPurchased.value = true;
    IAPManager.instance.purchaseChannelForTesting = null;
    IAPManager.instance.setSubscriptionTermForTesting(null);
  });

  Future<void> signIn(String provider) => client.auth.recoverSession(jsonEncode(_session(provider: provider)));

  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    EmailOtpAuth? emailAuth,
    Future<void> Function(OAuthProvider provider)? socialSignIn,
    Future<List<UserDevice>> Function()? loadDevices,
    Future<void> Function(UserDevice device)? removeDevice,
    Future<void> Function()? registerDevice,
    Future<void> Function()? restorePurchases,
    Future<void> Function()? manageSubscription,
    bool showDevices = false,
    bool showAccount = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        theme: BkTheme.build(Brightness.dark),
        home: PlanAccountPage(
          showDevices: showDevices,
          showAccount: showAccount,
          client: client,
          emailAuth: emailAuth ?? _FakeEmailOtpAuth(),
          socialSignIn: socialSignIn ?? (_) async {},
          loadDevices: loadDevices ?? () async => const [],
          currentDeviceId: () async => 'ios_this',
          currentPlatform: () async => 'ios',
          removeDevice: removeDevice ?? (_) async {},
          registerDevice: registerDevice ?? () async {},
          restorePurchases: restorePurchases ?? () async {},
          manageSubscription: manageSubscription ?? () async {},
          loadLastSynced: () async => DateTime.now().subtract(const Duration(minutes: 5)),
          hasBillingPortal: () async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inKey(String key, Finder finder) => find.descendant(of: find.byKey(ValueKey(key)), matching: finder);

  group('Base, signed out', () {
    testWidgets('the plan first, with what it covers and Go Pro; then Konto in the app\'s own buttons', (tester) async {
      await pumpPage(tester);

      expect(inKey('plan-summary', find.text(l.currentPlan)), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.planOneTimePurchase)), findsOneWidget);
      expect(inKey('plan-summary', find.byKey(const ValueKey('plan-base-line'))), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.goPro)), findsOneWidget);
      expect(inKey('plan-account', find.text(l.signInWithApple)), findsOneWidget);
      expect(inKey('plan-account', find.text(l.signInWithGoogle)), findsOneWidget);
      expect(find.byKey(EmailLoginForm.emailFieldKey), findsOneWidget);
      // Account first on the page? No: the plan leads on the store builds.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('plan-summary'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('plan-account'))).dy),
      );
    });

    testWidgets('opened to sign in: Konto is scrolled into view, not the big plan card', (tester) async {
      await pumpPage(tester, showAccount: true);
      final account = tester.getRect(find.byKey(const ValueKey('plan-account')));
      expect(account.top, greaterThanOrEqualTo(0));
      expect(account.top, lessThan(844 / 3), reason: 'Konto starts near the top of the screen');
    });

    testWidgets('Apple and Google sign in with their own branded buttons, labelled in the app\'s language', (
      tester,
    ) async {
      await pumpPage(tester);

      final buttons = tester.widgetList<SignInButton>(inKey('plan-account', find.byType(SignInButton))).toList();
      expect(buttons.map((b) => b.button), [Buttons.google, Buttons.apple]);
      expect(buttons.map((b) => b.text), [l.signInWithGoogle, l.signInWithApple]);
      for (final key in ['plan-sign-in-google', 'plan-sign-in-apple']) {
        expect(tester.getSize(find.byKey(ValueKey(key))).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('on Apple platforms Sign in with Apple comes first', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await pumpPage(tester);
        final buttons = tester.widgetList<SignInButton>(inKey('plan-account', find.byType(SignInButton))).toList();
        expect(buttons.map((b) => b.button).first, anyOf(Buttons.apple, Buttons.appleDark));
        expect(buttons.map((b) => b.button).last, Buttons.google);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Base: the paywall\'s Base line, then Go Pro; what Pro adds is the paywall\'s to say', (tester) async {
      await pumpPage(tester);

      final line = inKey('plan-summary', find.byKey(const ValueKey('plan-base-line')));
      expect(line, findsOneWidget);
      expect(
        tester.getTopLeft(line).dy,
        lessThan(tester.getTopLeft(inKey('plan-summary', find.text(l.goPro))).dy),
      );
      // No second list of Pro features beside the paywall's.
      expect(inKey('plan-summary', find.text(l.paywallFeelShiftTitle)), findsNothing);
      expect(inKey('plan-summary', find.text(l.paywallFeelGesturesTitle)), findsNothing);
      expect(find.byKey(const ValueKey('plan-see-plans')), findsNothing);
    });

    testWidgets('on the trial: one way to the plans, no lists; it opens the paywall', (tester) async {
      IAPManager.instance.isPurchased.value = false;
      await pumpPage(tester);

      final seePlans = inKey('plan-summary', find.byKey(const ValueKey('plan-see-plans')));
      expect(seePlans, findsOneWidget);
      expect(find.descendant(of: seePlans, matching: find.text(l.planSeePlans)), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.goPro)), findsNothing);
      expect(inKey('plan-summary', find.byKey(const ValueKey('plan-base-line'))), findsNothing);

      await tester.ensureVisible(seePlans);
      await tester.tap(seePlans);
      await tester.pumpAndSettle();
      expect(find.byType(Paywall), findsOneWidget);
      expect(find.byKey(const ValueKey('paywall-base-card')), findsOneWidget);
    });

    // Registered devices are Pro-only, so the trial shows no "Register this
    // device" — riders looked for it there and found nothing.
    testWidgets('on the trial: says registering the device comes with Pro', (tester) async {
      IAPManager.instance.isPurchased.value = false;
      await pumpPage(tester);
      expect(inKey('plan-summary', find.text(l.planTrialRegisterHint)), findsOneWidget);
    });

    testWidgets('names the picked trainer app on the shifting line, like the paywall', (tester) async {
      final wasScreenshotMode = screenshotMode;
      addTearDown(() {
        screenshotMode = wasScreenshotMode;
        core.settings.setTrainerApp(CustomApp());
      });
      screenshotMode = false;
      core.settings.setTrainerApp(MyWhoosh());
      await pumpPage(tester);
      expect(inKey('plan-summary', find.text(l.paywallBaseTitleNamed('MyWhoosh'))), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.paywallBaseShiftNamed('MyWhoosh'))), findsOneWidget);
    });

    testWidgets('GitHub and Facebook wait behind "More options"', (tester) async {
      await pumpPage(tester);
      expect(find.text(l.signInWithGithub), findsNothing);
      expect(find.text(l.signInWithFacebook), findsNothing);

      await tester.ensureVisible(find.byKey(const ValueKey('plan-more-options')));
      await tester.tap(find.byKey(const ValueKey('plan-more-options')));
      await tester.pumpAndSettle();

      expect(find.text(l.signInWithGithub), findsOneWidget);
      expect(find.text(l.signInWithFacebook), findsOneWidget);
      final more = tester.widgetList<SignInButton>(inKey('plan-account', find.byType(SignInButton)));
      expect(more.map((b) => b.button), containsAll([Buttons.gitHub, Buttons.facebook]));
    });

    testWidgets('sync and devices carry the PRO badge without Pro', (tester) async {
      await pumpPage(tester);
      expect(find.byKey(const ValueKey('plan-sync-row')), findsOneWidget);
      expect(find.byKey(const ValueKey('plan-devices-row')), findsOneWidget);
    });
  });

  testWidgets('code sent: the Konto group steps forward in place, nothing navigates', (tester) async {
    final auth = _FakeEmailOtpAuth();
    await pumpPage(tester, emailAuth: auth);

    await tester.enterText(find.byKey(EmailLoginForm.emailFieldKey), 'anna.radler@example.com');
    await tester.ensureVisible(find.byKey(EmailLoginForm.sendButtonKey));
    await tester.tap(find.byKey(EmailLoginForm.sendButtonKey));
    await tester.pumpAndSettle();

    expect(auth.sentTo, ['anna.radler@example.com']);
    expect(inKey('plan-account', find.byKey(EmailLoginForm.codeFieldKey)), findsOneWidget);
    expect(find.byType(PlanAccountPage), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-summary')), findsOneWidget);
    // "New code in …" and "Use a different address" sit centred under the code.
    final centre = tester.getCenter(find.byKey(const ValueKey('plan-account'))).dx;
    for (final key in [EmailLoginForm.resendButtonKey, EmailLoginForm.changeEmailKey]) {
      final label = find.descendant(of: find.byKey(key), matching: find.byType(RichText)).first;
      expect(tester.getCenter(label).dx, moreOrLessEquals(centre, epsilon: 1));
    }
  });

  testWidgets('a sign-in error shows inside Konto, in words, not as a raw exception', (tester) async {
    await pumpPage(tester, socialSignIn: (_) async => throw const AuthException('invalid_grant: boom'));

    await tester.ensureVisible(find.byKey(const ValueKey('plan-sign-in-google')));
    await tester.tap(find.byKey(const ValueKey('plan-sign-in-google')));
    await tester.pumpAndSettle();

    expect(inKey('plan-account', find.text(l.signInFailed)), findsOneWidget);
    expect(find.textContaining('invalid_grant'), findsNothing);
  });

  group('Pro, signed in', () {
    setUp(() => IAPManager.instance.setProForTesting(enabled: true));

    testWidgets('renewing: "Renews on", active on this device, signed in with Apple', (tester) async {
      final until = DateTime(2026, 11, 4);
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(
          renewal: SubscriptionRenewal.renews,
          until: until,
          period: SubscriptionPeriod.monthly,
          store: SubscriptionStore.appStore,
        ),
      );
      await signIn('apple');
      await pumpPage(tester);

      expect(inKey('plan-summary', find.text(l.proActiveOnThisDevice)), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.subscriptionRenewsOn(formatPlanDate(until)))), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.paywall_monthly)), findsOneWidget);
      expect(inKey('plan-account', find.text('anna.radler@example.com')), findsOneWidget);
      expect(inKey('plan-account', find.text(l.signedInWith('Apple'))), findsOneWidget);
      expect(inKey('plan-account', find.text(l.logout)), findsOneWidget);
      expect(find.byKey(EmailLoginForm.emailFieldKey), findsNothing);
    });

    testWidgets('the PRO plan name stands alone, without a second PRO badge', (tester) async {
      await signIn('apple');
      await pumpPage(tester);
      expect(inKey('plan-summary', find.byType(ProBadge)), findsNothing);
    });

    testWidgets('phone: a compact Manage link in the plan card, the full row under Purchases', (tester) async {
      var managed = 0;
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(
          renewal: SubscriptionRenewal.renews,
          until: DateTime(2026, 11, 4),
          store: SubscriptionStore.appStore,
        ),
      );
      await signIn('apple');
      await pumpPage(tester, manageSubscription: () async => managed++);

      expect(inKey('plan-summary', find.text(l.manageSubscription)), findsNothing);
      await tester.tap(inKey('plan-summary', find.byKey(const ValueKey('plan-manage-link'))));
      await tester.pumpAndSettle();
      expect(managed, 1);
      expect(find.byKey(const ValueKey('plan-manage-subscription')), findsOneWidget);
    });

    testWidgets('not renewing: "Active until", never "Renews on"', (tester) async {
      final until = DateTime(2026, 11, 4);
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(renewal: SubscriptionRenewal.ends, until: until, store: SubscriptionStore.appStore),
      );
      await signIn('google');
      await pumpPage(tester);

      expect(find.text(l.subscriptionActiveUntil(formatPlanDate(until))), findsOneWidget);
      expect(find.text(l.subscriptionRenewsOn(formatPlanDate(until))), findsNothing);
    });

    testWidgets('a billing issue names the problem and the way to fix it', (tester) async {
      var managed = 0;
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(
          renewal: SubscriptionRenewal.billingIssue,
          until: DateTime(2026, 11, 4),
          store: SubscriptionStore.appStore,
        ),
      );
      await signIn('apple');
      await pumpPage(tester, manageSubscription: () async => managed++);

      expect(inKey('plan-summary', find.text(l.subscriptionBillingIssue)), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.subscriptionBillingIssueBody)), findsOneWidget);
      await tester.tap(inKey('plan-summary', find.text(l.manageSubscription)));
      await tester.pumpAndSettle();
      expect(managed, 1);
    });

    testWidgets('devices inline: this one marked, the others removable after a confirmation', (tester) async {
      final removed = <String>[];
      await signIn('apple');
      await pumpPage(
        tester,
        loadDevices: () async => [
          _device('ios_this', 'ios', lastSeen: DateTime.now()),
          _device('macos_air', 'macos', name: 'MacBook Air'),
          _device('windows_pc', 'windows'),
        ],
        removeDevice: (d) async => removed.add(d.deviceId),
      );

      expect(inKey('plan-device-ios_this', find.text(l.thisDevice)), findsOneWidget);
      expect(inKey('plan-device-ios_this', find.text(l.removeDevice)), findsNothing);
      expect(inKey('plan-device-macos_air', find.text('MacBook Air')), findsOneWidget);
      expect(inKey('plan-device-windows_pc', find.text(l.removeDevice)), findsOneWidget);

      final remove = inKey('plan-device-macos_air', find.text(l.removeDevice));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.text(l.removeDeviceTitle('MacBook Air')), findsOneWidget);

      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(removed, isEmpty);

      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plan-remove-confirm')));
      await tester.pumpAndSettle();
      expect(removed, ['macos_air']);
    });

    testWidgets('the sync row says when it last synced, in words', (tester) async {
      await signIn('apple');
      await pumpPage(tester);
      expect(inKey('plan-sync-row', find.text(l.lastSyncedAt(l.relativeMinutesAgo(5)))), findsOneWidget);
    });
  });

  group('Pro on the account, not on this device', () {
    setUp(() => IAPManager.instance.setProForTesting(enabled: true, registeredDevice: false));

    testWidgets('the plan card becomes the fix and registers this device', (tester) async {
      var registered = 0;
      await signIn('google');
      await pumpPage(tester, registerDevice: () async => registered++);

      expect(inKey('plan-unregistered', find.text(l.proUnregisteredTitle)), findsOneWidget);
      expect(inKey('plan-devices', find.text(l.deviceNotRegistered)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plan-register-device')));
      await tester.pumpAndSettle();
      expect(registered, 1);
    });

    testWidgets('at the device limit the list right below is the way out', (tester) async {
      await signIn('google');
      await pumpPage(
        tester,
        loadDevices: () async => [_device('ios_old', 'ios', name: 'iPhone 12')],
        registerDevice: () async => throw const DeviceLimitReachedError(platform: 'ios', maxDevices: 1, devices: []),
      );

      await tester.tap(find.byKey(const ValueKey('plan-register-device')));
      await tester.pumpAndSettle();

      expect(inKey('plan-devices', find.text(l.deviceLimitRemoveOne('iOS'))), findsOneWidget);
      expect(inKey('plan-device-ios_old', find.text(l.removeDevice)), findsOneWidget);
    });
  });

  group('purchases', () {
    testWidgets('store builds offer Restore purchases', (tester) async {
      var restored = 0;
      await pumpPage(tester, restorePurchases: () async => restored++);

      final row = find.byKey(const ValueKey('plan-restore-purchases'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(restored, 1);
    });

    testWidgets('the Mac App Store subscription is managed from here too', (tester) async {
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.macAppStore;
      IAPManager.instance.setProForTesting(enabled: true);
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(
          renewal: SubscriptionRenewal.renews,
          until: DateTime(2026, 11, 4),
          store: SubscriptionStore.macAppStore,
        ),
      );
      await pumpPage(tester);
      expect(inKey('plan-manage-subscription', find.text(l.manageInMacAppStore)), findsOneWidget);
    });

    testWidgets('a Stripe subscription bought on the computer is managed from the phone too', (tester) async {
      var managed = 0;
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.playStore;
      IAPManager.instance.setProForTesting(enabled: true);
      IAPManager.instance.setSubscriptionTermForTesting(
        SubscriptionTerm(
          renewal: SubscriptionRenewal.unknown,
          until: DateTime(2026, 12, 1),
          store: SubscriptionStore.billingPortal,
        ),
      );
      await signIn('email');
      await pumpPage(tester, manageSubscription: () async => managed++);

      final row = find.byKey(const ValueKey('plan-manage-subscription'));
      expect(inKey('plan-manage-subscription', find.text(l.manageInBillingPortal)), findsOneWidget);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(managed, 1);
    });

    testWidgets('Linux: no restore, and Konto above Go Pro with the Linux note', (tester) async {
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.linuxDirect;
      await pumpPage(tester);

      expect(find.byKey(const ValueKey('plan-restore-purchases')), findsNothing);
      expect(inKey('plan-account', find.text(l.linuxSubscriptionsRequireYouToBeLoggedIn)), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('plan-account'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('plan-summary'))).dy),
      );
    });

    testWidgets('Linux: Base is tagged free, not a one-time purchase', (tester) async {
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.linuxDirect;
      await pumpPage(tester);
      expect(inKey('plan-summary', find.text(l.planFreeOnLinux)), findsOneWidget);
      expect(inKey('plan-summary', find.text(l.planOneTimePurchase)), findsNothing);
    });

    testWidgets('Linux: Pro is managed in the Stripe billing portal', (tester) async {
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.linuxDirect;
      IAPManager.instance.setProForTesting(enabled: true);
      await signIn('email');
      await pumpPage(tester);
      expect(find.byKey(const ValueKey('plan-manage-subscription')), findsOneWidget);
    });

    testWidgets('the Windows download: no restore, and Konto above Go Pro', (tester) async {
      IAPManager.instance.purchaseChannelForTesting = PurchaseChannel.windowsDirect;
      IAPManager.instance.isPurchased.value = false;
      await pumpPage(tester);

      expect(find.byKey(const ValueKey('plan-restore-purchases')), findsNothing);
      expect(inKey('plan-account', find.text(l.windowsSubscriptionsRequireYouToBeLoggedIn)), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('plan-account'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('plan-summary'))).dy),
      );
    });
  });

  testWidgets('a store Pro without an account is told what signing in brings', (tester) async {
    IAPManager.instance.setProForTesting(enabled: true);
    await pumpPage(tester);
    expect(inKey('plan-account', find.text(l.signInToBringProToOtherDevices)), findsOneWidget);
  });

  testWidgets('desktop: a centred column, Konto and Purchases side by side', (tester) async {
    IAPManager.instance.setProForTesting(enabled: true);
    IAPManager.instance.setSubscriptionTermForTesting(
      SubscriptionTerm(
        renewal: SubscriptionRenewal.renews,
        until: DateTime(2026, 11, 4),
        store: SubscriptionStore.appStore,
      ),
    );
    await signIn('apple');
    await pumpPage(tester, size: const Size(1280, 800));

    expectCentredPageColumn(tester, maxWidth: BkPageColumn.defaultMaxWidth);
    final account = tester.getRect(find.byKey(const ValueKey('plan-account')));
    final purchases = tester.getRect(find.byKey(const ValueKey('plan-purchases')));
    expect(account.top, moreOrLessEquals(purchases.top, epsilon: 1));
    expect(account.right, lessThan(purchases.left));
    // Manage lives once, under Purchases, right there beside Konto.
    expect(find.text(l.manageSubscription), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-manage-link')), findsNothing);
  });
}
