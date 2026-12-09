// A rider who owned Pro signed into their account while an entitlements fetch
// for the previous (anonymous) session was still running. The `signedIn` auth
// event asks for `refresh(force: true)`, but that joined the running fetch, so
// the app kept the anonymous account's entitlements (no Pro) and did not ask
// again for ten minutes. These tests wire a real SupabaseClient to a fake HTTP
// transport that holds the first get-entitlements call open while the session
// changes.
import 'dart:async';
import 'dart:convert';

import 'package:bike_control/services/device_identity_service.dart';
import 'package:bike_control/services/entitlements_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

String _b64(Map<String, dynamic> json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

String _jwt(String userId) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.'
    '${_b64({'sub': userId, 'exp': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000})}.sig';

const _anonymousUser = 'anonymous-user';
const _proUser = 'pro-user';

Map<String, dynamic> _sessionJson(String userId) => {
  'access_token': _jwt(userId),
  'token_type': 'bearer',
  'expires_in': 3600,
  'refresh_token': 'refresh-$userId',
  'user': {
    'id': userId,
    'aud': 'authenticated',
    'created_at': '2026-12-09T00:00:00Z',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'is_anonymous': userId == _anonymousUser,
  },
};

class _FakeBackend extends http.BaseClient {
  final List<String> entitlementCallsBy = [];

  /// When set, the next get-entitlements call waits for it before answering.
  Completer<void>? holdNextCall;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/functions/v1/get-entitlements')) {
      return _json(request, <String, dynamic>{}, status: 404);
    }
    final token = request.headers['Authorization']!.substring('Bearer '.length);
    final userId = (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1])))) as Map)['sub'];
    entitlementCallsBy.add(userId as String);

    final hold = holdNextCall;
    holdNextCall = null;
    if (hold != null) await hold.future;

    return _json(request, {
      'entitlements': [
        if (userId == _proUser)
          {'product_key': 'pro_lifetime', 'status': 'active', 'active_until': null, 'source': 'stripe'},
      ],
      'is_registered_device': true,
    });
  }

  http.StreamedResponse _json(http.BaseRequest request, dynamic body, {int status = 200}) {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      request: request,
      headers: const {'content-type': 'application/json'},
    );
  }
}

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

class _FakeDeviceIdentity extends DeviceIdentityService {
  @override
  Future<String?> currentPlatform() async => 'windows';

  @override
  Future<String> getOrCreateDeviceId() async => 'device-1';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeBackend backend;
  late SupabaseClient client;
  late EntitlementsService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backend = _FakeBackend();
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      httpClient: backend,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      isolate: _SynchronousJsonIsolate(),
    );
    await client.auth.setInitialSession(jsonEncode(_sessionJson(_anonymousUser)));
    service = EntitlementsService(client, deviceIdentityService: _FakeDeviceIdentity());
  });

  tearDown(() => client.dispose());

  /// Starts a refresh whose request stays open until the returned completer
  /// is completed, and waits until that request has reached the backend.
  Future<(Future<void>, Completer<void>)> startHeldRefresh({required bool force}) async {
    final hold = Completer<void>();
    backend.holdNextCall = hold;
    final running = service.refresh(force: force);
    while (backend.entitlementCallsBy.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    return (running, hold);
  }

  test('a forced refresh after signing in fetches again instead of joining the anonymous fetch', () async {
    final (running, hold) = await startHeldRefresh(force: false);

    // The rider signs into their Pro account while that call is still open.
    await client.auth.setInitialSession(jsonEncode(_sessionJson(_proUser)));
    final afterSignIn = service.refresh(force: true);

    hold.complete();
    await Future.wait([running, afterSignIn]);

    expect(backend.entitlementCallsBy, [_anonymousUser, _proUser]);
    expect(service.hasActivePro, isTrue);
  });

  test('several forced refreshes during one running fetch share a single follow-up fetch', () async {
    final (running, hold) = await startHeldRefresh(force: true);

    await client.auth.setInitialSession(jsonEncode(_sessionJson(_proUser)));
    final first = service.refresh(force: true);
    final second = service.refresh(force: true);

    hold.complete();
    await Future.wait([running, first, second]);

    expect(backend.entitlementCallsBy, [_anonymousUser, _proUser]);
    expect(service.hasActivePro, isTrue);
  });

  test('a non-forced refresh still joins the running fetch', () async {
    final (running, hold) = await startHeldRefresh(force: true);

    final joined = service.refresh();

    hold.complete();
    await Future.wait([running, joined]);

    expect(backend.entitlementCallsBy, [_anonymousUser]);
  });
}
