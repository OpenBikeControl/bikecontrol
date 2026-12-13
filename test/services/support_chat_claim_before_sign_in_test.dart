// A rider who wrote in the support chat anonymously and then signs in from
// Plan & Konto (a provider button or the email code) switches the client to
// that account. Each of those sign-ins keeps the anonymous session first, so
// the app-wide auth listener (main.dart) can claim the chat afterwards.
import 'dart:convert';

import 'package:bike_control/services/email_otp_auth_service.dart';
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/utils/auth/social_sign_in.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _FakeAuthHttp extends http.BaseClient {
  final List<http.Request> claimRequests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    final path = request.url.path;
    if (path.endsWith('/auth/v1/verify')) {
      return _json(_sessionJson(anonymous: false, id: 'account-id', email: 'rider@example.com'));
    }
    if (path.endsWith('/auth/v1/token') && request.url.queryParameters['grant_type'] == 'password') {
      return _json(_sessionJson(anonymous: false, id: 'account-id', email: 'review@example.com'));
    }
    if (path.endsWith('/functions/v1/claim-support-chat')) {
      claimRequests.add(req);
      return _json({'claimed': true, 'chat_id': 'chat-1'});
    }
    return _json(<String, dynamic>{}, status: 404);
  }

  http.StreamedResponse _json(Map<String, dynamic> body, {int status = 200}) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    status,
    headers: const {'content-type': 'application/json'},
  );
}

Map<String, dynamic> _sessionJson({required bool anonymous, String id = 'anon-id', String? email}) => {
  'access_token': 'token-of-$id',
  'token_type': 'bearer',
  'expires_in': 3600,
  'refresh_token': 'refresh-$id',
  'user': {
    'id': id,
    'aud': 'authenticated',
    'created_at': '2026-12-09T00:00:00Z',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'is_anonymous': anonymous,
    'email': ?email,
  },
};

class _InMemoryAsyncStorage extends GotrueAsyncStorage {
  final _store = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _store[key];

  @override
  Future<void> setItem({required String key, required String value}) async => _store[key] = value;

  @override
  Future<void> removeItem({required String key}) async => _store.remove(key);
}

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeAuthHttp fakeHttp;
  late SupabaseClient client;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    fakeHttp = _FakeAuthHttp();
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      httpClient: fakeHttp,
      authOptions: AuthClientOptions(autoRefreshToken: false, pkceAsyncStorage: _InMemoryAsyncStorage()),
    );
  });

  tearDown(() => client.dispose());

  String? pendingClaim() => core.settings.prefs.getString(FeedbackSubmissionService.pendingChatClaimKey);

  test('the email code sign-in keeps the anonymous session, and the chat is claimed afterwards', () async {
    await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));

    await SupabaseEmailOtpAuth(supabase: client).verifyCode(email: 'rider@example.com', code: '123456');

    expect(pendingClaim(), 'token-of-anon-id');
    expect(client.auth.currentUser!.id, 'account-id');
    expect(await FeedbackSubmissionService(client: client).claimChatIfPending(), isTrue);
    expect(jsonDecode(fakeHttp.claimRequests.single.body), {'anonymous_access_token': 'token-of-anon-id'});
  });

  test('the review password sign-in keeps the anonymous session too', () async {
    await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));

    await SupabaseEmailOtpAuth(supabase: client).signInWithPassword(email: 'review@example.com', password: 'pw');

    expect(pendingClaim(), 'token-of-anon-id');
  });

  test('a browser provider sign-in keeps the anonymous session before leaving for the browser', () async {
    final launcher = _FakeUrlLauncher();
    final previous = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await client.auth.recoverSession(jsonEncode(_sessionJson(anonymous: true)));

      await signInWithProvider(client, OAuthProvider.github);

      expect(launcher.launchedUrls, hasLength(1));
      expect(pendingClaim(), 'token-of-anon-id');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('no anonymous session, nothing kept', () async {
    await SupabaseEmailOtpAuth(supabase: client).verifyCode(email: 'rider@example.com', code: '123456');

    expect(pendingClaim(), isNull);
  });
}
