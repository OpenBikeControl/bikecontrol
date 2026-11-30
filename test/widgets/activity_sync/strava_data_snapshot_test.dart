// Every place Strava data shows in the app, for Strava's API review
// ("screenshots of ALL places Strava data is shown"):
//   1. Settings → Connected accounts: the athlete's name, and the states
//      around it (not connected, connected, needs reconnecting).
//   2. A ride's Export rows: the upload's state and the "View on Strava"
//      link to the uploaded activity. The desktop Export menu shows the same.
// Writes build/snapshots/strava-*.png.
import 'dart:convert';
import 'dart:typed_data';

import 'package:bike_control/services/activity_sync/activity_sync_api.dart';
import 'package:bike_control/services/activity_sync/activity_sync_service.dart';
import 'package:bike_control/services/workout/past_workout.dart';
import 'package:bike_control/services/workout/ride_upload_record.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/widgets/activity_sync/activity_sync_section.dart';
import 'package:bike_control/widgets/rides/ride_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/ride_fixtures.dart';
import '../../helpers/ride_rig.dart';
import '../../widget_snapshot.dart';

Future<ActivitySyncService> _service(Map<String, Object?> body) async {
  final service = ActivitySyncService(
    api: ActivitySyncApi(
      baseUrl: 'https://x/activity-sync',
      anonKey: 'anon',
      accessToken: () async => 't',
      client: MockClient((_) async => http.Response(jsonEncode(body), 200)),
    ),
    prefs: await SharedPreferences.getInstance(),
    isSignedIn: () => true,
    openUrl: (_) async => true,
    platform: 'ios',
    readBytes: (_) async => Uint8List(0),
    recordUpload: (ride, _, _) async => ride,
    onError: (_, _, _) {},
  );
  await service.refresh();
  return service;
}

Map<String, Object?> _strava({bool connected = true, bool reauth = false}) => {
  'available': ['strava'],
  'connections': [
    if (connected) {'provider': 'strava', 'athlete_name': 'Jo Rider', 'reauth_required': reauth},
  ],
};

PastWorkout _withUpload(PastWorkout ride, RideUploadRecord? record) => PastWorkout(
  file: ride.file,
  startedAt: ride.startedAt,
  sizeBytes: ride.sizeBytes,
  summary: ride.summary!.copyWith(uploads: {'strava': ?record}),
);

Widget _labelled(String label, Widget child) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  spacing: 8,
  children: [Text(label).small.muted, child],
);

Future<void> main() async {
  await ensureSnapshotHarness();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    debugHostPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugHostPlatformOverride = null);
  });

  testWidgets('Settings → Connected accounts', (tester) async {
    late ActivitySyncService notConnected, connected, reauth;
    await tester.runAsync(() async {
      notConnected = await _service(_strava(connected: false));
      connected = await _service(_strava());
      reauth = await _service(_strava(reauth: true));
    });
    await captureWidget(
      tester,
      name: 'strava-1-settings',
      width: 420,
      builder: (context) => Column(
        spacing: 24,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _labelled('Not connected', ActivitySyncSection(sync: notConnected)),
          _labelled('Connected: the athlete name from Strava', ActivitySyncSection(sync: connected)),
          _labelled('Strava revoked the token', ActivitySyncSection(sync: reauth)),
        ],
      ),
    );
  });

  final rowStates = <(String, String, RideUploadRecord?)>[
    ('2-ride-not-uploaded', 'A ride, connected, not uploaded yet', null),
    ('3-ride-processing', 'Strava is still processing the upload', const RideUploadRecord(state: 'processing', uploadId: '1')),
    ('4-ride-uploaded', 'Uploaded: links to the activity on Strava', const RideUploadRecord(state: 'ready', activityUrl: 'https://www.strava.com/activities/1')),
    ('5-ride-failed', 'The upload failed', const RideUploadRecord(state: 'failed')),
  ];
  for (final (name, label, record) in rowStates) {
    testWidgets('Ride export: $label', (tester) async {
      late PastWorkout ride;
      await tester.runAsync(() async {
        core.activitySync = await _service(_strava());
        final rig = await RideRig.install(store: null);
        ride = _withUpload(await saveSampleRide(rig.repository), record);
      });
      await captureWidget(
        tester,
        name: 'strava-$name',
        width: 420,
        builder: (context) => _labelled(label, RideExportRows(ride: ride)),
      );
    });
  }
}
