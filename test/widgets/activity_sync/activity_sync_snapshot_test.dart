import 'dart:convert';
import 'dart:typed_data';

import 'package:bike_control/services/activity_sync/activity_sync_api.dart';
import 'package:bike_control/services/activity_sync/activity_sync_service.dart';
import 'package:bike_control/widgets/activity_sync/activity_sync_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    platform: 'macos',
    readBytes: (_) async => Uint8List(0),
    recordUpload: (ride, _, _) async => ride,
    onError: (_, _, _) {},
  );
  await service.refresh();
  return service;
}

Future<void> main() async {
  await ensureSnapshotHarness();
  testWidgets('Connected accounts section', (tester) async {
    late ActivitySyncService disconnected;
    late ActivitySyncService connected;
    await tester.runAsync(() async {
      disconnected = await _service({'available': ['strava', 'intervals'], 'connections': <Object>[]});
      connected = await _service({
        'available': ['strava', 'intervals'],
        'connections': [
          {'provider': 'strava', 'athlete_name': 'Jo Rider', 'reauth_required': false},
        ],
      });
    });
    await captureWidget(
      tester,
      name: 'activity_sync_section',
      width: 420,
      locales: const ['en', 'de'],
      builder: (context) => Column(
        spacing: 24,
        children: [ActivitySyncSection(sync: disconnected), ActivitySyncSection(sync: connected)],
      ),
    );
  });
}
