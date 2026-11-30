import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bike_control/services/activity_sync/activity_sync_api.dart';
import 'package:bike_control/services/activity_sync/activity_sync_service.dart';
import 'package:bike_control/services/workout/past_workout.dart';
import 'package:bike_control/services/workout/ride_upload_record.dart';
import 'package:bike_control/services/workout/workout_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = 'https://x.supabase.co/functions/v1/activity-sync';

PastWorkout _ride({Map<String, RideUploadRecord> uploads = const {}}) => PastWorkout(
  file: File('/rides/workout-20261129T110000Z.fit'),
  startedAt: DateTime.utc(2026, 11, 29, 11),
  sizeBytes: 3,
  summary: WorkoutSummary(
    startedAt: DateTime.utc(2026, 11, 29, 11),
    activeDuration: const Duration(minutes: 40),
    avgPowerW: 200,
    maxPowerW: 400,
    avgCadenceRpm: 90,
    avgSpeedKph: 30,
    distanceKm: 20,
    avgHeartRateBpm: 140,
    maxHeartRateBpm: 170,
    sampleCount: 2400,
    uploads: uploads,
  ),
);

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

class _Rig {
  _Rig(this.handler);

  final Future<http.Response> Function(http.Request request) handler;
  final requests = <http.Request>[];
  final opened = <Uri>[];
  final recorded = <(ActivityService, RideUploadRecord)>[];
  final errors = <String>[];
  bool signedIn = true;
  Future<String> Function() accessToken = () async => 'session-token';
  Future<PastWorkout> Function(PastWorkout ride, ActivityService s, RideUploadRecord record)? recordOverride;

  late ActivitySyncService service;

  Future<void> init() async {
    SharedPreferences.setMockInitialValues({});
    service = ActivitySyncService(
      api: ActivitySyncApi(
        baseUrl: _base,
        anonKey: 'anon',
        accessToken: () => accessToken(),
        client: MockClient((r) {
          requests.add(r);
          return handler(r);
        }),
      ),
      prefs: await SharedPreferences.getInstance(),
      isSignedIn: () => signedIn,
      openUrl: (url) async {
        opened.add(url);
        return true;
      },
      platform: 'macos',
      readBytes: (_) async => Uint8List.fromList([14, 16, 1]),
      recordUpload: (ride, s, record) async {
        recorded.add((s, record));
        if (recordOverride case final override?) return override(ride, s, record);
        return PastWorkout(
          file: ride.file,
          startedAt: ride.startedAt,
          sizeBytes: ride.sizeBytes,
          summary: ride.summary?.copyWith(uploads: {...?ride.summary?.uploads, s.id: record}),
        );
      },
      onError: (e, s, context) => errors.add(context),
      sleep: (_) async {},
    );
  }
}

final _connected = {
  'available': ['strava'],
  'connections': [
    {'provider': 'strava', 'athlete_name': 'Jo Rider', 'connected_at': '2026-11-29T10:00:00Z', 'reauth_required': false},
  ],
};

void main() {
  test('connections parse; unknown providers are ignored', () {
    final c = ActivityConnections.fromJson({
      'available': ['strava', 'intervals', 'garmin'],
      'connections': [
        {'provider': 'strava', 'athlete_name': 'Jo', 'reauth_required': true},
        {'provider': 'nope'},
      ],
    });
    expect(c.available, {ActivityService.strava, ActivityService.intervals});
    expect(c[ActivityService.strava]?.athleteName, 'Jo');
    expect(c.isConnected(ActivityService.strava), isFalse, reason: 'needs reconnecting');
  });

  test('every call carries the session and the anon key', () async {
    final rig = _Rig((_) async => _json(200, _connected));
    await rig.init();
    await rig.service.refresh();
    final r = rig.requests.single;
    expect(r.url.toString(), '$_base/connections');
    expect(r.headers['Authorization'], 'Bearer session-token');
    expect(r.headers['apikey'], 'anon');
    expect(rig.service.isConnected(ActivityService.strava), isTrue);
  });

  test('signed out asks nothing', () async {
    final rig = _Rig((_) async => _json(200, _connected));
    await rig.init();
    rig.signedIn = false;
    await rig.service.refresh();
    expect(rig.requests, isEmpty);
  });

  test('connect opens the consent page and waits for the connection to appear', () async {
    var polls = 0;
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/connect')) {
        expect(jsonDecode(r.body), {'provider': 'strava', 'platform': 'macos'});
        return _json(200, {'authorize_url': 'https://www.strava.com/oauth/authorize?state=s'});
      }
      polls++;
      return _json(200, polls < 3 ? {'available': ['strava'], 'connections': []} : _connected);
    });
    await rig.init();
    expect(await rig.service.connect(ActivityService.strava), isTrue);
    expect(rig.opened.single.host, 'www.strava.com');
    expect(polls, 3);
    expect(rig.service.isConnecting(ActivityService.strava), isFalse);
  });

  test('a cancelled connect stops waiting', () async {
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/connect')) return _json(200, {'authorize_url': 'https://x/'});
      return _json(200, {'available': ['strava'], 'connections': []});
    });
    await rig.init();
    final pending = rig.service.connect(ActivityService.strava);
    rig.service.cancelConnect(ActivityService.strava);
    expect(await pending, isFalse);
  });

  test('upload sends the raw .fit with a stable ride id, then follows Strava until it is ready', () async {
    var statusPolls = 0;
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/upload')) {
        expect(r.url.queryParameters, {'provider': 'strava', 'ride_id': 'workout-20261129T110000Z'});
        expect(r.bodyBytes, [14, 16, 1]);
        return _json(200, {'provider': 'strava', 'state': 'processing', 'upload_id': '555'});
      }
      statusPolls++;
      expect(r.url.queryParameters, {'provider': 'strava', 'upload_id': '555'});
      return _json(
        200,
        statusPolls < 2
            ? {'state': 'processing', 'upload_id': '555'}
            : {'state': 'ready', 'upload_id': '555', 'activity_url': 'https://www.strava.com/activities/42'},
      );
    });
    await rig.init();
    final updated = await rig.service.upload(_ride(), ActivityService.strava);
    expect(updated.summary?.uploads['strava']?.state, 'ready');
    expect(updated.summary?.uploads['strava']?.activityUrl, 'https://www.strava.com/activities/42');
    expect(rig.service.isUploading(updated, ActivityService.strava), isFalse);
  });

  test('a reconnect error refreshes the connection state and rethrows', () async {
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/upload')) return _json(401, {'error': 'reauth_required'});
      return _json(200, {'available': ['strava'], 'connections': []});
    });
    await rig.init();
    await expectLater(
      rig.service.upload(_ride(), ActivityService.strava),
      throwsA(isA<ActivitySyncException>().having((e) => e.needsReconnect, 'needsReconnect', isTrue)),
    );
    await pumpEventQueue();
    expect(rig.requests.map((r) => r.url.path), contains(endsWith('/connections')));
  });

  group('a missing or unrefreshable session', () {
    test('is an auth failure, not a network one, and sends nothing', () async {
      final rig = _Rig((_) async => _json(200, _connected));
      await rig.init();
      rig.accessToken = () async => throw StateError('no session');
      await expectLater(
        rig.service.upload(_ride(), ActivityService.strava),
        throwsA(
          isA<ActivitySyncException>()
              .having((e) => e.code, 'code', 'auth')
              .having((e) => e.needsSignIn, 'needsSignIn', isTrue),
        ),
      );
      expect(rig.requests, isEmpty);
    });

    test('an ActivitySyncException from the token source keeps its code', () async {
      final rig = _Rig((_) async => _json(200, _connected));
      await rig.init();
      rig.accessToken = () async => throw const ActivitySyncException('network');
      await expectLater(
        rig.service.upload(_ride(), ActivityService.strava),
        throwsA(isA<ActivitySyncException>().having((e) => e.code, 'code', 'network')),
      );
    });

    test('is reported from refresh instead of swallowed', () async {
      final rig = _Rig((_) async => _json(200, _connected));
      await rig.init();
      rig.accessToken = () async => throw StateError('refresh failed');
      await rig.service.refresh();
      expect(rig.errors, ['ActivitySync.refresh']);
    });

    test('is reported from the automatic upload', () async {
      final rig = _Rig((_) async => _json(200, _connected));
      await rig.init();
      await rig.service.refresh();
      rig.accessToken = () async => throw StateError('refresh failed');
      await rig.service.onRideSaved(_ride());
      expect(rig.errors, ['ActivitySync.autoUpload.strava']);
      expect(rig.recorded.single.$2.state, 'failed');
    });
  });

  group('a Strava status poll that fails', () {
    Future<http.Response> handler(http.Request r) async {
      if (r.url.path.endsWith('/connections')) return _json(200, _connected);
      if (r.url.path.endsWith('/upload')) {
        return _json(200, {'provider': 'strava', 'state': 'processing', 'upload_id': '555'});
      }
      return _json(502, {'error': 'upstream_error'});
    }

    test('keeps the upload id, so the next try resumes instead of uploading again', () async {
      final rig = _Rig(handler);
      await rig.init();
      final updated = await rig.service.upload(_ride(), ActivityService.strava);
      expect(rig.recorded.first.$2.state, 'processing', reason: 'written before polling');
      expect(rig.recorded.first.$2.uploadId, '555');
      final record = updated.summary!.uploads['strava']!;
      expect(record.state, 'processing');
      expect(record.uploadId, '555');
      expect(rig.errors, ['ActivitySync.settle.strava']);
      expect(rig.requests.where((r) => r.url.path.endsWith('/upload')), hasLength(1));
    });

    test('the automatic upload keeps the upload id too', () async {
      final rig = _Rig(handler);
      await rig.init();
      await rig.service.onRideSaved(_ride());
      expect(rig.recorded.last.$2.state, 'processing');
      expect(rig.recorded.last.$2.uploadId, '555');
    });
  });

  test('a failing write of the failed state does not escape the automatic upload', () async {
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/connections')) return _json(200, _connected);
      return _json(502, {'error': 'upstream_error'});
    });
    await rig.init();
    rig.recordOverride = (_, _, _) async => throw const FileSystemException('disk full');
    await rig.service.onRideSaved(_ride());
    expect(rig.errors, ['ActivitySync.autoUpload.strava', 'ActivitySync.autoUpload.strava.record']);
  });

  test('a saved ride goes to every connected service with auto-upload on', () async {
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/connections')) {
        return _json(200, {
          'available': ['strava', 'intervals'],
          'connections': [
            {'provider': 'strava', 'reauth_required': false},
            {'provider': 'intervals', 'reauth_required': false},
          ],
        });
      }
      return _json(200, {
        'state': 'ready',
        'activity_url': 'https://example/${r.url.queryParameters['provider']}',
      });
    });
    await rig.init();
    await rig.service.setAutoUpload(ActivityService.intervals, false);
    await rig.service.onRideSaved(_ride());
    expect(rig.recorded.map((e) => e.$1), [ActivityService.strava]);
  });

  test('a failed automatic upload stays on the ride instead of interrupting', () async {
    final rig = _Rig((r) async {
      if (r.url.path.endsWith('/connections')) return _json(200, _connected);
      return _json(502, {'error': 'upstream_error'});
    });
    await rig.init();
    await rig.service.onRideSaved(_ride());
    expect(rig.recorded.single.$2.state, 'failed');
    expect(rig.errors, ['ActivitySync.autoUpload.strava']);
  });

  test('uploads survive the sidecar round trip', () {
    final ride = _ride(
      uploads: {
        'strava': const RideUploadRecord(state: 'ready', activityUrl: 'https://www.strava.com/activities/1'),
        'intervals': const RideUploadRecord(state: 'processing', uploadId: '9'),
      },
    );
    final back = WorkoutSummary.fromJson(jsonDecode(jsonEncode(ride.summary!.toJson())) as Map<String, Object?>);
    expect(back.uploads, ride.summary!.uploads);
    expect(WorkoutSummary.fromJson(_ride().summary!.toJson()).uploads, isEmpty);
  });
}
