import 'package:flutter/widgets.dart' show Locale;
import 'package:bike_control/gen/l10n.dart';
import 'dart:convert';

import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yet_another_json_isolate/yet_another_json_isolate.dart';

class _FakeHttp extends http.BaseClient {
  final List<http.Request> assistantRequests = [];
  final List<Map<String, dynamic>> feedbackBodies = [];
  int feedbackStatus = 200;
  int signUps = 0;
  int signUpStatus = 200;
  int status = 200;
  Map<String, dynamic> body = const {'reply': 'Put the Click into pairing mode.', 'suggest_support': false};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    if (request.url.path.endsWith('/auth/v1/signup')) {
      signUps++;
      if (signUpStatus != 200) return _json(request, {'msg': 'refused'}, status: signUpStatus);
      return _json(request, _sessionJson());
    }
    if (request.url.path.endsWith('/functions/v1/help-assistant-feedback')) {
      feedbackBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      return _json(request, {'ok': true}, status: feedbackStatus);
    }
    if (request.url.path.endsWith('/functions/v1/help-assistant')) {
      assistantRequests.add(req);
      return _json(request, body, status: status);
    }
    return _json(request, <String, dynamic>{}, status: 404);
  }

  http.StreamedResponse _json(http.BaseRequest request, dynamic body, {int status = 200}) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    status,
    request: request,
    headers: const {'content-type': 'application/json'},
  );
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

Map<String, dynamic> _sessionJson() => {
  'access_token': 'test-access-token',
  'token_type': 'bearer',
  'expires_in': 3600,
  'refresh_token': 'test-refresh-token',
  'user': {
    'id': 'user-id',
    'aud': 'authenticated',
    'created_at': '2026-08-24T00:00:00Z',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'is_anonymous': true,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeHttp fakeHttp;
  late SupabaseClient client;
  late HelpAssistantService service;
  late int diagnosticsCalls;
  late List<String> answered;

  setUp(() {
    fakeHttp = _FakeHttp();
    client = SupabaseClient(
      'https://example.test',
      'test-anon-key',
      httpClient: fakeHttp,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      isolate: _SynchronousJsonIsolate(),
    );
    diagnosticsCalls = 0;
    answered = [];
    service = HelpAssistantService(
      supabase: client,
      onAnswered: answered.add,
      contextBuilder: () async => {'platform': 'android', 'trainer_app': 'MyWhoosh'},
      diagnosticsBuilder: () async {
        diagnosticsCalls++;
        return 'Status: Pro (User ID: \$RCAnonymousID:abc)\nrider@example.com connected\nLogs: ok';
      },
    );
  });

  tearDown(() => client.dispose());

  const conversation = [
    HelpAssistantTurn.rider('My Click is not found'),
    HelpAssistantTurn.assistant('Is its LED blinking?'),
    HelpAssistantTurn.rider('No'),
  ];

  test('sends the conversation and the setup, and returns the reply', () async {
    final reply = await service.ask(conversation);

    expect(reply.text, 'Put the Click into pairing mode.');
    expect(reply.suggestSupport, isFalse);
    final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
    expect(sent['messages'], [
      {'role': 'user', 'content': 'My Click is not found'},
      {'role': 'assistant', 'content': 'Is its LED blinking?'},
      {'role': 'user', 'content': 'No'},
    ]);
    expect(sent['context'], {'platform': 'android', 'trainer_app': 'MyWhoosh'});
  });

  test('sends one conversation id per service, as a UUID', () async {
    await service.ask(conversation);
    await service.ask(conversation);
    final ids = [
      for (final r in fakeHttp.assistantRequests) (jsonDecode(r.body) as Map<String, dynamic>)['conversation_id'],
    ];
    expect(ids[0], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(ids[1], ids[0]);

    final other = HelpAssistantService(supabase: client, contextBuilder: () async => {}, onAnswered: (_) {});
    await other.ask(conversation);
    expect((jsonDecode(fakeHttp.assistantRequests.last.body) as Map)['conversation_id'], isNot(ids[0]));
  });

  test('starts an anonymous session when the rider has none', () async {
    await service.ask(conversation);
    expect(fakeHttp.signUps, 1);
    await service.ask(conversation);
    expect(fakeHttp.signUps, 1, reason: 'the session is reused');
  });

  test('throws HelpAssistantException when no session can be started', () async {
    fakeHttp.signUpStatus = 500;
    await expectLater(service.ask(conversation), throwsA(isA<HelpAssistantException>()));
    expect(fakeHttp.assistantRequests, isEmpty);
  });

  test('passes suggest_support through', () async {
    fakeHttp.body = {'reply': 'Please contact support.', 'suggest_support': true};
    final reply = await service.ask(conversation);
    expect(reply.suggestSupport, isTrue);
  });

  test('sends only the most recent turns, starting with the rider', () async {
    final long = [
      for (var i = 0; i < 30; i++) i.isEven ? HelpAssistantTurn.rider('q$i') : HelpAssistantTurn.assistant('a$i'),
      const HelpAssistantTurn.rider('last'),
    ];
    await service.ask(long);
    final messages = (jsonDecode(fakeHttp.assistantRequests.single.body) as Map)['messages'] as List;
    expect(messages.length, lessThanOrEqualTo(HelpAssistantService.maxTurns));
    expect(messages.first['role'], 'user');
    expect(messages.last, {'role': 'user', 'content': 'last'});
  });

  test('throws HelpAssistantException when the function fails', () async {
    fakeHttp.status = 502;
    fakeHttp.body = {'error': 'upstream'};
    expect(() => service.ask(conversation), throwsA(isA<HelpAssistantException>()));
  });

  test('throws HelpAssistantException on an empty reply', () async {
    fakeHttp.body = {'reply': '', 'suggest_support': false};
    expect(() => service.ask(conversation), throwsA(isA<HelpAssistantException>()));
  });

  test('leaves the log out unless the rider shares it', () async {
    await service.ask(conversation);
    final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
    expect(sent.containsKey('diagnostics'), isFalse);
    expect(diagnosticsCalls, 0);
  });

  test('sends the shared log without the user ID or emails, gathered once', () async {
    await service.ask(conversation, shareDiagnostics: true);
    await service.ask(conversation, shareDiagnostics: true);
    final sent = jsonDecode(fakeHttp.assistantRequests.last.body) as Map<String, dynamic>;
    expect(sent['diagnostics'], 'Status: Pro\n[email] connected\nLogs: ok');
    expect(diagnosticsCalls, 1);
  });

  test('the preview shows exactly the setup and the log a question sends', () async {
    final setup = await service.setupContext();
    final log = await service.diagnosticsPreview();
    await service.ask(conversation, shareDiagnostics: true);

    final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
    expect(setup, sent['context']);
    expect(log, sent['diagnostics']);
    expect(diagnosticsCalls, 1, reason: 'the previewed log is the one sent, not a second gather');
  });

  test('the request preview is the body the question sends, without the log', () async {
    final preview = await service.requestPreview(conversation);
    await service.ask(conversation);

    final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
    expect(jsonDecode(jsonEncode(preview)), sent);
    expect(preview.keys, containsAll(['messages', 'context', 'conversation_id', 'entry_point']));
  });

  test('a failing log gather still sends the question', () async {
    final failing = HelpAssistantService(
      supabase: client,
      contextBuilder: () async => {},
      onAnswered: (_) {},
      diagnosticsBuilder: () async => throw StateError('no log'),
    );
    final reply = await failing.ask(conversation, shareDiagnostics: true);
    expect(reply.text, isNotEmpty);
    final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
    expect(sent.containsKey('diagnostics'), isFalse);
  });

  String conversationIdOf(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['conversation_id'] as String;

  test('returns the stored turn id with the reply', () async {
    fakeHttp.body = {'reply': 'Answer', 'suggest_support': false, 'turn_id': 'turn-1'};
    expect((await service.ask(conversation)).turnId, 'turn-1');
    fakeHttp.body = {'reply': 'Answer', 'suggest_support': false};
    expect((await service.ask(conversation)).turnId, isNull);
  });

  test('sends where the assistant was opened from', () async {
    await service.ask(conversation);
    expect((jsonDecode(fakeHttp.assistantRequests.single.body) as Map)['entry_point'], 'help_center');

    final fromTroubleshooting = HelpAssistantService(
      supabase: client,
      contextBuilder: () async => {},
      entryPoint: 'troubleshooting',
      onAnswered: (_) {},
    );
    await fromTroubleshooting.ask(conversation);
    expect((jsonDecode(fakeHttp.assistantRequests.last.body) as Map)['entry_point'], 'troubleshooting');
  });

  group('the screen the assistant was opened from', () {
    const screen = AssistantScreenContext(
      id: AssistantScreenId.deviceDetails,
      name: 'Zwift Click V2',
      details: ['Left side: waiting for unlock', 'Battery 74%'],
    );

    test('goes into the context, and is in the preview too', () async {
      final fromScreen = HelpAssistantService(
        supabase: client,
        contextBuilder: () async => {'platform': 'android'},
        entryPoint: screen.entryPoint,
        screen: screen,
        onAnswered: (_) {},
      );
      final preview = await fromScreen.requestPreview(conversation);
      await fromScreen.ask(conversation);

      final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
      expect(sent['entry_point'], 'screen_device_details');
      expect(sent['context'], {
        'platform': 'android',
        'screen': {
          'name': 'Zwift Click V2',
          'details': ['Left side: waiting for unlock', 'Battery 74%'],
        },
      });
      expect(jsonDecode(jsonEncode(preview)), sent);
    });

    test('is not sent once the rider removed it', () async {
      final fromScreen = HelpAssistantService(
        supabase: client,
        contextBuilder: () async => {'platform': 'android'},
        screen: screen,
        onAnswered: (_) {},
      );
      fromScreen.screen = null;
      await fromScreen.ask(conversation);
      final sent = jsonDecode(fakeHttp.assistantRequests.single.body) as Map<String, dynamic>;
      expect((sent['context'] as Map).containsKey('screen'), isFalse);
      expect((await fromScreen.requestPreview(conversation))['context'], {'platform': 'android'});
    });

    test('the rider\'s setup is not changed by it', () async {
      final setup = <String, dynamic>{'platform': 'android'};
      final fromScreen = HelpAssistantService(
        supabase: client,
        contextBuilder: () async => setup,
        screen: screen,
        onAnswered: (_) {},
      );
      await fromScreen.ask(conversation);
      expect(setup, {'platform': 'android'});
    });
  });

  test('reports each answered conversation once it is answered', () async {
    await service.ask(conversation);
    expect(answered, [conversationIdOf(fakeHttp.assistantRequests.single)]);

    fakeHttp.status = 502;
    fakeHttp.body = {'error': 'upstream'};
    await expectLater(service.ask(conversation), throwsA(isA<HelpAssistantException>()));
    expect(answered, hasLength(1), reason: 'a failed question is no answer');
  });

  test('rate sends the rating and, on thumbs down, the reasons', () async {
    await service.rate('turn-1', HelpAssistantRating.up);
    await service.rate(
      'turn-2',
      HelpAssistantRating.down,
      reasons: {HelpAssistantReason.wrong, HelpAssistantReason.tooLong},
    );
    expect(fakeHttp.feedbackBodies, [
      {'action': 'rate', 'turn_id': 'turn-1', 'rating': 'up', 'reasons': <String>[]},
      {
        'action': 'rate',
        'turn_id': 'turn-2',
        'rating': 'down',
        'reasons': ['wrong', 'too_long'],
      },
    ]);
  });

  test('reportEscalation sends this conversation', () async {
    await service.ask(conversation);
    await service.reportEscalation();
    expect(fakeHttp.feedbackBodies.single, {
      'action': 'escalate',
      'conversation_id': conversationIdOf(fakeHttp.assistantRequests.single),
    });
  });

  test('reportOutcome sends the ride time in UTC', () async {
    await service.reportOutcome('c-1', DateTime.utc(2026, 12, 6, 18));
    expect(fakeHttp.feedbackBodies.single, {
      'action': 'outcome',
      'conversation_id': 'c-1',
      'rode_at': '2026-12-06T18:00:00.000Z',
    });
  });

  test('feedback failures never reach the rider', () async {
    fakeHttp.feedbackStatus = 500;
    await service.rate('turn-1', HelpAssistantRating.up);
    await service.reportEscalation();
  });

  test('reportOutcome tells the caller whether it was saved', () async {
    expect(await service.reportOutcome('c-1', DateTime.utc(2026)), isTrue);
    fakeHttp.feedbackStatus = 500;
    expect(await service.reportOutcome('c-1', DateTime.utc(2026)), isFalse);
  });

  test('sanitizeDiagnostics keeps the start and end of an oversized log', () {
    final log = 'HEAD${'x' * 200000}TAIL';
    final clipped = sanitizeDiagnostics(log);
    expect(clipped, startsWith('HEAD'));
    expect(clipped, endsWith('TAIL'));
    expect(clipped.length, lessThanOrEqualTo(HelpAssistantService.maxDiagnosticsChars));
  });

  test('sanitizeDiagnostics removes purchase and account IDs in every form, and keeps the rest of the line', () {
    const uuid = '5b0c2a1e-9d3f-4c6b-8a7e-1f2d3c4b5a69';
    final cleaned = sanitizeDiagnostics(
      [
        'Status: Pro (User ID: \$RCAnonymousID:0123abcd)',
        '2026-12-07 10:00:00 - User ID: \$RCAnonymousID:0123abcd at 2026-12-07 09:59:58.000Z',
        '2026-12-07 10:00:01 - User ID: $uuid at 2026-12-07 09:59:59.000Z',
        '2026-12-07 10:00:02 - Redeemed purchase ID: ABC-123',
        'Purchase result: PurchaseResult(CustomerInfo(\$RCAnonymousID:ffee0011, 2026-12-07))',
        'Signed in as user $uuid',
        'Subscribing to notifications for 00001826-0000-1000-8000-00805f9b34fb',
      ].join('\n'),
    );
    expect(cleaned.split('\n'), [
      'Status: Pro',
      '2026-12-07 10:00:00 - User ID: [id] at 2026-12-07 09:59:58.000Z',
      '2026-12-07 10:00:01 - User ID: [id] at 2026-12-07 09:59:59.000Z',
      '2026-12-07 10:00:02 - Redeemed purchase ID: [id]',
      'Purchase result: PurchaseResult(CustomerInfo([id], 2026-12-07))',
      'Signed in as user [id]',
      'Subscribing to notifications for 00001826-0000-1000-8000-00805f9b34fb',
    ]);
  });

  test('UI labels: the names that differ in the rider\'s language, none in English', () async {
    final de = await AppLocalizations.load(const Locale('de'));
    final labels = helpAssistantUiLabels(de);
    expect(labels['Edit buttons'], de.rideEditButtons);
    expect(labels['Devices'], de.navDevices);
    final en = await AppLocalizations.load(const Locale('en'));
    expect(helpAssistantUiLabels(en), isEmpty);
  });
}
