// The chat's account card offers email + OTP and all four of LoginPage's
// providers (Google, Apple, GitHub, Facebook) on every platform, each one
// using the native id-token sheet where it exists here and the browser
// everywhere else. `SupportAccountLinkCard` talks to a real `SupabaseClient`
// through `FeedbackSubmissionService` — same "swap the transport, keep the
// real types" approach test/services/feedback_submission_service_test.dart
// uses — so these tests exercise the actual request shapes: the id-token
// grant, the sign-in `launchUrl` (intercepted via `UrlLauncherPlatform`) and
// the `claim-support-chat` call.
//
// The thing the "with a chat" tests pin: a provider signs in (switching to
// the account's user id) and then claims the anonymous chat, so the chat a
// rider already wrote is not left behind. See support_account_link_card.dart.
//
// Which mechanism a provider uses (native vs. browser) is driven by
// `defaultTargetPlatform` rather than `dart:io`'s `Platform`, so
// `debugDefaultTargetPlatformOverride` can force it here — see
// social_sign_in.dart.
import 'dart:convert';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show installLoggerErrorListener;
import 'package:bike_control/pages/support_chat/widgets/support_account_link_card.dart';
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/utils/auth/social_sign_in.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:prop/utils/shared.dart' show Logger;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_button/sign_in_button.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

/// Fake transport for the subset of Supabase's Auth and Functions APIs
/// [FeedbackSubmissionService] can reach: the id-token sign-in grant
/// (`/auth/v1/token?grant_type=id_token`), `/auth/v1/user` (the email link),
/// the `claim-support-chat` edge function, and the identity-*linking*
/// authorize endpoint, recorded only so tests can assert nothing links.
class _FakeAuthHttp extends http.BaseClient {
  final List<http.Request> signupRequests = [];
  final List<http.Request> idTokenRequests = [];
  final List<http.Request> authorizeRequests = [];
  final List<http.Request> userUpdateRequests = [];
  final List<http.Request> claimRequests = [];
  int claimStatus = 200;

  /// When true, `updateUser(email:)` fails the way GoTrue does for an address
  /// that already belongs to another account.
  bool emailTaken = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    final path = request.url.path;

    if (path.endsWith('/functions/v1/claim-support-chat')) {
      claimRequests.add(req);
      return _json(
        claimStatus == 200 ? {'claimed': true, 'chat_id': 'chat-1'} : {'error': 'Failed to move your support chat'},
        status: claimStatus,
      );
    }
    if (path.endsWith('/auth/v1/signup')) {
      signupRequests.add(req);
      return _json(_sessionJson(anonymous: true));
    }
    if (path.endsWith('/auth/v1/token') && request.url.queryParameters['grant_type'] == 'id_token') {
      idTokenRequests.add(req);
      // The account's own user id: a sign-in switches users.
      return _json(_sessionJson(anonymous: false, email: 'rider@gmail.com', id: 'account-id'));
    }
    // Must come before the plain '/auth/v1/user' branch below — the
    // identity-linking authorize endpoint, a different path from it.
    if (path.contains('/user/identities/authorize')) {
      authorizeRequests.add(req);
      return _json({'url': 'https://example.test/oauth-redirect'});
    }
    if (path.endsWith('/auth/v1/user')) {
      userUpdateRequests.add(req);
      // beginEmailLink's updateUser(email:) lands here; that alone doesn't
      // flip is_anonymous (only confirming the OTP code does).
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      if (emailTaken && body['email'] != null) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({'code': 'email_exists', 'message': 'Email address already registered by another user'}),
            ),
          ),
          422,
          headers: const {'content-type': 'application/json', 'x-supabase-api-version': '2024-01-01'},
        );
      }
      return _json(_sessionJson(anonymous: true)['user'] as Map<String, dynamic>);
    }
    return _json(<String, dynamic>{}, status: 404);
  }

  http.StreamedResponse _json(Map<String, dynamic> body, {int status = 200}) {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: const {'content-type': 'application/json'},
    );
  }
}

Map<String, dynamic> _sessionJson({required bool anonymous, String? email, String id = 'user-id'}) {
  return {
    'access_token': 'test-access-token',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'test-refresh-token',
    'user': {
      'id': id,
      'aud': 'authenticated',
      'created_at': '2026-08-24T00:00:00Z',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'is_anonymous': anonymous,
      if (email != null) 'email': email,
    },
  };
}

/// Minimal in-memory PKCE code-verifier store — GoTrue's browser-redirect
/// `linkIdentity` needs *some* `GotrueAsyncStorage` to stash the code
/// verifier before its authorize round trip; a bare `SupabaseClient` in a
/// test needs its own rather than the one `Supabase.initialize` sets up in
/// the real app.
class _InMemoryAsyncStorage extends GotrueAsyncStorage {
  final _store = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _store[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _store[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _store.remove(key);
  }
}

/// Records every URL passed to `launchUrl` instead of hitting a real
/// platform channel, so the browser-redirect link's hand-off is
/// assertable — same fake as help_center_sections_test.dart's
/// `_FakeUrlLauncher`, redefined locally since that one is private to its
/// own file.
class _FakeUrlLauncher extends UrlLauncherPlatform {
  final List<String> launchedUrls = [];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrls.add(url);
    return true;
  }
}

/// JSON on the calling isolate, same as support_chat_page_test.dart's.
class _SynchronousJsonIsolate extends YAJsonIsolate {
  @override
  Future<void> initialize() async {}

  @override
  Future<String> encode(Object? json) async => jsonEncode(json);

  @override
  Future<dynamic> decode(String json) async => jsonDecode(json);

  @override
  Future<void> dispose() async {}
}

/// Runs [body] with `debugDefaultTargetPlatformOverride` set to [platform],
/// resetting it synchronously before returning — even on failure — so
/// Flutter's post-test invariant check (`debugAssertAllFoundationVarsUnset`,
/// which runs *inside* `testWidgets`'s own body, before `tearDown`/
/// `addTearDown` hooks ever fire) sees it unset again. Mirrors the pattern
/// Flutter's own test suite uses for the same variable, e.g.
/// `flutter/test/material/expansion_tile_test.dart`.
Future<void> withPlatform(TargetPlatform platform, Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;
  late _FakeAuthHttp fakeHttp;
  late _FakeUrlLauncher fakeLauncher;
  late SupabaseClient client;
  late FeedbackSubmissionService accountService;
  late List<Object> recordedErrors;

  setUpAll(() async {
    l10n = await AppLocalizations.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    fakeHttp = _FakeAuthHttp();
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      httpClient: fakeHttp,
      // pkceAsyncStorage: only the browser-redirect tests below touch the
      // PKCE code-verifier path, but it's inert for the id-token/email
      // tests, so it's simplest to supply it once here rather than per test.
      authOptions: AuthClientOptions(autoRefreshToken: false, pkceAsyncStorage: _InMemoryAsyncStorage()),
      // The functions client (the chat claim) encodes JSON on an isolate,
      // which never advances under the widget test's fake clock.
      isolate: _SynchronousJsonIsolate(),
    );
    accountService = FeedbackSubmissionService(client: client, prefs: prefs);

    fakeLauncher = _FakeUrlLauncher();
    final previousLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = fakeLauncher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

    // The failure-path tests check that their errors are recorded, not
    // swallowed. Trip the install guard first (it only assigns once per
    // isolate), then swap in a listener that only collects.
    installLoggerErrorListener();
    recordedErrors = [];
    Logger.onRecordError = (_, error, _) => recordedErrors.add(error);
    addTearDown(() => Logger.onRecordError = null);
  });

  tearDown(() {
    client.dispose();
  });

  Future<void> pumpCard(
    WidgetTester tester, {
    Future<GoogleIdTokenResult> Function()? googleIdTokenFetcher,
    Future<AppleIdTokenResult> Function()? appleIdTokenFetcher,
  }) {
    return tester.pumpWidget(
      ShadcnApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: Scaffold(
          child: SupportAccountLinkCard(
            accountService: accountService,
            googleIdTokenFetcher: googleIdTokenFetcher,
            appleIdTokenFetcher: appleIdTokenFetcher,
          ),
        ),
      ),
    );
  }

  /// Finds the one [SignInButton] wired to [button] — more robust than a
  /// positional index into `find.byType(SignInButton)` now that all four
  /// providers always render in a fixed order.
  Finder signInButtonFor(Buttons button) {
    return find.byWidgetPredicate((w) => w is SignInButton && w.button == button);
  }

  /// Simulates a browser sign-in landing: supabase_flutter exchanges the
  /// callback and the client switches to the signed-in account's session.
  Future<void> simulateSignInLanding() {
    // A different user id than the anonymous fixture: a sign-in switches
    // users, and recoverSession only emits an auth event when the id changes.
    return client.auth.recoverSession(
      jsonEncode(_sessionJson(anonymous: false, email: 'rider@gmail.com', id: 'account-id')),
    );
  }

  group('provider set — no platform gating', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('shows Google, Apple, GitHub and Facebook on $platform, matching LoginPage exactly', (tester) async {
        await withPlatform(platform, () async {
          await pumpCard(tester);
          await tester.pump();

          expect(find.byType(SignInButton), findsNWidgets(4));
          expect(signInButtonFor(Buttons.google), findsOneWidget);
          expect(signInButtonFor(Buttons.apple), findsOneWidget);
          expect(signInButtonFor(Buttons.gitHub), findsOneWidget);
          expect(signInButtonFor(Buttons.facebook), findsOneWidget);
        });
      });
    }

    testWidgets('hides all four once an email code is already in flight', (tester) async {
      await withPlatform(TargetPlatform.android, () async {
        await pumpCard(tester);
        await tester.pump();
        await tester.enterText(find.byKey(const ValueKey('support-account-email-field')), 'rider@example.com');
        await tester.tap(find.byKey(const ValueKey('support-account-email-send')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('support-account-code-field')), findsOneWidget);
        expect(find.byType(SignInButton), findsNothing);
      });
    });
  });

  // Chat 54a00d6b: linking a Google account onto the anonymous chat session
  // failed first because manual linking was off, then because that Google
  // account already was its own BikeControl account. The card now signs in
  // like LoginPage either way and claims the anonymous chat for the account
  // it lands on (claim-support-chat), so the chat comes along.
  group('with a chat: signs in, then claims the chat', () {
    Future<void> pumpCardWithChat(WidgetTester tester, {VoidCallback? onLinked}) {
      return tester.pumpWidget(
        ShadcnApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Scaffold(
            child: SupportAccountLinkCard(
              accountService: accountService,
              hasChat: () => true,
              onLinked: onLinked,
              googleIdTokenFetcher: () async =>
                  const GoogleIdTokenResult(idToken: 'google-id', accessToken: 'g-access'),
              appleIdTokenFetcher: () async => const AppleIdTokenResult(idToken: 'apple-id', rawNonce: 'raw-nonce'),
            ),
          ),
        ),
      );
    }

    Map<String, dynamic> claimBody() => jsonDecode(fakeHttp.claimRequests.single.body) as Map<String, dynamic>;

    for (final (platform, button) in [(TargetPlatform.android, Buttons.google), (TargetPlatform.iOS, Buttons.apple)]) {
      testWidgets('$button on $platform signs in with the id token, then claims the chat', (tester) async {
        await withPlatform(platform, () async {
          await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));
          var onLinkedCalls = 0;

          await pumpCardWithChat(tester, onLinked: () => onLinkedCalls++);
          await tester.pump();

          await tester.tap(signInButtonFor(button));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final grant = jsonDecode(fakeHttp.idTokenRequests.single.body) as Map<String, dynamic>;
          expect(grant['link_identity'], isNull, reason: 'a sign-in, not a link');
          expect(fakeHttp.authorizeRequests, isEmpty);
          expect(claimBody(), {'anonymous_access_token': 'test-access-token'});
          expect(find.byKey(const ValueKey('support-account-linked')), findsOneWidget);
          expect(onLinkedCalls, 1);
        });
      });
    }

    for (final (platform, button, provider) in [
      (TargetPlatform.macOS, Buttons.google, 'google'),
      (TargetPlatform.windows, Buttons.gitHub, 'github'),
      (TargetPlatform.android, Buttons.facebook, 'facebook'),
    ]) {
      testWidgets('$button on $platform opens the normal sign-in page, then claims once it lands', (tester) async {
        await withPlatform(platform, () async {
          await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));
          var onLinkedCalls = 0;

          await pumpCardWithChat(tester, onLinked: () => onLinkedCalls++);
          await tester.pump();
          final card = tester.state<SupportAccountLinkCardState>(find.byType(SupportAccountLinkCard));

          await tester.tap(signInButtonFor(button));
          await tester.pumpAndSettle();

          expect(fakeHttp.authorizeRequests, isEmpty, reason: 'no identity linking');
          final launched = Uri.parse(fakeLauncher.launchedUrls.single);
          expect(launched.path, '/auth/v1/authorize');
          expect(launched.queryParameters['provider'], provider);
          expect(card.signInPending, isTrue, reason: 'a message sent now would land in the chat being moved');
          expect(fakeHttp.claimRequests, isEmpty);

          await simulateSignInLanding();
          await tester.pumpAndSettle();

          expect(claimBody(), {'anonymous_access_token': 'test-access-token'});
          expect(find.byKey(const ValueKey('support-account-linked')), findsOneWidget);
          expect(card.signInPending, isFalse);
          expect(onLinkedCalls, 1);
        });
      });
    }

    testWidgets('a failed claim shows the generic failure and keeps the claim for a retry', (tester) async {
      await withPlatform(TargetPlatform.android, () async {
        await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));
        fakeHttp.claimStatus = 500;

        await pumpCardWithChat(tester);
        await tester.pump();

        await tester.tap(signInButtonFor(Buttons.google));
        await tester.pumpAndSettle();

        expect(find.text(l10n.supportAccountLinkFailed), findsOneWidget);
        expect(find.byKey(const ValueKey('support-account-linked')), findsNothing);
        expect(accountService.hasPendingChatClaim, isTrue);
        expect(recordedErrors, isNotEmpty);
      });
    });
  });

  // A browser sign-in Supabase refuses comes back as an error redirect, which
  // supabase_flutter turns into an error on the auth-state stream. The card
  // used to only record it: the rider came back to the app and nothing
  // happened.
  group('browser sign-in refused after the redirect', () {
    /// The callback Supabase Auth sends when its /callback fails
    /// (`redirectErrors`: the error in the query and again in the fragment).
    Uri errorCallback({required String error, String? code, required String description}) {
      final params = {'error': error, 'error_code': ?code, 'error_description': description};
      final query = Uri(queryParameters: params).query;
      return Uri.parse('bikecontrol://login/?$query#$query&sb=');
    }

    /// Replays supabase_flutter's `_handleDeeplink` for [uri]: exchange it,
    /// and push an AuthException onto the auth-state stream.
    Future<void> deliverCallback(Uri uri) async {
      try {
        await client.auth.getSessionFromUrl(uri);
      } on AuthException catch (e, s) {
        // ignore: invalid_use_of_internal_member
        client.auth.notifyException(e, s);
      }
    }

    testWidgets('any other refusal shows the generic failure message', (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));

        await pumpCard(tester);
        await tester.pump();

        await tester.tap(signInButtonFor(Buttons.gitHub));
        await tester.pumpAndSettle();

        await deliverCallback(errorCallback(error: 'server_error', description: 'Unable to exchange external code'));
        await tester.pumpAndSettle();

        expect(find.text(l10n.supportAccountLinkFailed), findsOneWidget);
      });
    });

    testWidgets('an auth error with no browser sign-in under way shows nothing', (tester) async {
      await withPlatform(TargetPlatform.macOS, () async {
        await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));

        await pumpCard(tester);
        await tester.pump();

        await deliverCallback(
          errorCallback(error: 'invalid_request', code: 'identity_already_exists', description: 'Already linked'),
        );
        await tester.pumpAndSettle();

        expect(find.text(l10n.supportAccountLinkFailed), findsNothing);
      });
    });
  });

  // Chat d0b7e017: a Windows rider tapped the header's "Sign In" before
  // writing anything and chose Apple. The card created an anonymous session
  // just to link Apple onto it, and GoTrue refused with
  // `manual_linking_disabled` (manual identity linking is off for the
  // project). Linking also could never have reached the purchase, because
  // that Apple ID already was its own account. With no chat written yet there
  // is nothing to orphan, so the card signs in with the provider instead,
  // exactly like LoginPage.
  group('no chat yet: signs in, nothing to claim', () {
    Future<void> pumpCardBeforeFirstMessage(
      WidgetTester tester, {
      Future<AppleIdTokenResult> Function()? appleIdTokenFetcher,
    }) {
      return tester.pumpWidget(
        ShadcnApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: const [AppLocalizations.delegate],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Scaffold(
            child: SupportAccountLinkCard(
              accountService: accountService,
              hasChat: () => false,
              appleIdTokenFetcher: appleIdTokenFetcher,
            ),
          ),
        ),
      );
    }

    testWidgets('Apple on Windows opens the normal sign-in page, not the identity-link endpoint', (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        expect(client.auth.currentSession, isNull);

        await pumpCardBeforeFirstMessage(tester);
        await tester.pump();

        await tester.tap(signInButtonFor(Buttons.apple));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(fakeHttp.authorizeRequests, isEmpty, reason: 'linkIdentity needs manual linking, which is off');
        expect(fakeHttp.signupRequests, isEmpty, reason: 'no throwaway anonymous user just to link onto');
        expect(fakeLauncher.launchedUrls, hasLength(1));
        final launched = Uri.parse(fakeLauncher.launchedUrls.single);
        expect(launched.path, '/auth/v1/authorize');
        expect(launched.queryParameters['provider'], 'apple');
        expect(find.text(l10n.supportAccountLinkFailed), findsNothing);
      });
    });

    testWidgets('a browser sign-in stays pending until it lands or is cancelled', (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        await pumpCardBeforeFirstMessage(tester);
        await tester.pump();
        final card = tester.state<SupportAccountLinkCardState>(find.byType(SupportAccountLinkCard));
        expect(card.signInPending, isFalse);

        await tester.tap(signInButtonFor(Buttons.apple));
        await tester.pumpAndSettle();

        expect(card.signInPending, isTrue, reason: 'a message sent now would be orphaned by the sign-in');
        expect(find.text(l10n.supportSignInPendingHint), findsOneWidget);

        await tester.ensureVisible(find.byKey(const ValueKey('support-account-sign-in-cancel')));
        await tester.tap(find.byKey(const ValueKey('support-account-sign-in-cancel')));
        await tester.pumpAndSettle();

        expect(card.signInPending, isFalse);
        expect(find.text(l10n.supportSignInPendingHint), findsNothing);
      });
    });

    testWidgets('Apple on iOS signs in with the id token instead of linking it', (tester) async {
      await withPlatform(TargetPlatform.iOS, () async {
        await pumpCardBeforeFirstMessage(
          tester,
          appleIdTokenFetcher: () async => const AppleIdTokenResult(idToken: 'fake-apple-id-token', rawNonce: 'nonce'),
        );
        await tester.pump();

        await tester.tap(signInButtonFor(Buttons.apple));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(fakeHttp.signupRequests, isEmpty);
        expect(fakeHttp.idTokenRequests, hasLength(1));
        final body = jsonDecode(fakeHttp.idTokenRequests.single.body) as Map<String, dynamic>;
        expect(body['link_identity'], isNull, reason: 'a sign-in, not a link');
        expect(find.byKey(const ValueKey('support-account-linked')), findsOneWidget);
      });
    });
  });

  group('email already belongs to another account', () {
    Future<void> sendEmail(WidgetTester tester, String email) async {
      await tester.enterText(find.byKey(const ValueKey('support-account-email-field')), email);
      await tester.tap(find.byKey(const ValueKey('support-account-email-send')));
      await tester.pumpAndSettle();
    }

    testWidgets('explains that the address already has an account instead of a generic failure', (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));
        fakeHttp.emailTaken = true;

        await pumpCard(tester);
        await tester.pump();
        await sendEmail(tester, 'taken@example.com');

        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('support-account-email-taken')), findsOneWidget);
        expect(find.text(l10n.supportAccountLinkFailed), findsNothing);
        // Still on the email step: no code was sent, so no code field.
        expect(find.byKey(const ValueKey('support-account-code-field')), findsNothing);
        expect(find.byKey(const ValueKey('support-account-email-field')), findsOneWidget);
        expect(recordedErrors, isNotEmpty, reason: 'the failure is still recorded, not swallowed');
        // The anonymous session, and with it the chat, is left untouched.
        expect(client.auth.currentSession!.user.isAnonymous, isTrue);
        expect(client.auth.currentSession!.user.id, 'user-id');
      });
    });

    testWidgets('a different address afterwards clears the message and moves on to the code step', (tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));
        fakeHttp.emailTaken = true;

        await pumpCard(tester);
        await tester.pump();
        await sendEmail(tester, 'taken@example.com');
        expect(find.byKey(const ValueKey('support-account-email-taken')), findsOneWidget);

        fakeHttp.emailTaken = false;
        await sendEmail(tester, 'new@example.com');

        expect(find.byKey(const ValueKey('support-account-email-taken')), findsNothing);
        expect(find.byKey(const ValueKey('support-account-code-field')), findsOneWidget);
      });
    });
  });

  group('width cap', () {
    testWidgets('caps content width and centers it on a wide desktop window instead of stretching full width', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await withPlatform(TargetPlatform.windows, () async {
        await pumpCard(tester);
        await tester.pump();

        // Same idiom and value as ClickV2OnboardingPage's own fix — see
        // support_account_link_card.dart's `_capped`.
        final cap = find.byWidgetPredicate((w) => w is ConstrainedBox && w.constraints.maxWidth == 720);
        expect(cap, findsOneWidget);
        expect(tester.getSize(cap).width, 720);

        final capLeft = tester.getTopLeft(cap).dx;
        final capRight = tester.getTopRight(cap).dx;
        expect(capLeft, closeTo(1400 - capRight, 0.5), reason: 'centered, not pinned to an edge');
      });
    });
  });
}
