// The upload action behind the Export rows and the desktop Export menu.
import 'dart:convert';
import 'dart:typed_data';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate, navigatorKey;
import 'package:bike_control/services/activity_sync/activity_sync_api.dart';
import 'package:bike_control/services/activity_sync/activity_sync_service.dart';
import 'package:bike_control/services/workout/past_workout.dart';
import 'package:bike_control/services/workout/ride_upload_record.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/rides/ride_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/ride_fixtures.dart';
import '../../helpers/ride_rig.dart';

class _Backend {
  final requests = <String>[];
  Future<String> Function() accessToken = () async => 't';

  Future<ActivitySyncService> install() async {
    final service = ActivitySyncService(
      api: ActivitySyncApi(
        baseUrl: 'https://x/activity-sync',
        anonKey: 'anon',
        accessToken: () => accessToken(),
        client: MockClient((r) async {
          requests.add(r.url.path);
          if (r.url.path.endsWith('/connections')) {
            return http.Response(
              jsonEncode({
                'available': ['strava'],
                'connections': [
                  {'provider': 'strava', 'reauth_required': false},
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'state': 'ready', 'activity_url': 'https://www.strava.com/activities/9'}), 200);
        }),
      ),
      prefs: await SharedPreferences.getInstance(),
      isSignedIn: () => true,
      openUrl: (_) async => true,
      platform: 'macos',
      readBytes: (_) async => Uint8List(3),
      recordUpload: (ride, _, _) async => ride,
      onError: (_, _, _) {},
    );
    await service.refresh();
    requests.clear();
    core.activitySync = service;
    return service;
  }
}

PastWorkout _withUpload(PastWorkout ride, RideUploadRecord? record) => PastWorkout(
  file: ride.file,
  startedAt: ride.startedAt,
  sizeBytes: ride.sizeBytes,
  summary: ride.summary!.copyWith(uploads: {'strava': ?record}),
);

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppLocalizations l10n;
  setUpAll(() async => l10n = await AppLocalizations.load(const Locale('en')));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    RideRig.reset();
  });

  Future<BuildContext> pump(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      ShadcnApp(
        navigatorKey: navigatorKey,
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return context;
  }

  // The phone row never offered these again; the desktop menu re-uploaded.
  for (final record in const [RideUploadRecord(state: 'duplicate'), RideUploadRecord(state: 'ready')]) {
    testWidgets('a ride already on Strava (${record.state}, no link) is not uploaded again', (tester) async {
      final backend = _Backend();
      late PastWorkout ride;
      await tester.runAsync(() async {
        await backend.install();
        final rig = await RideRig.install(store: null);
        ride = _withUpload(await saveSampleRide(rig.repository), record);
      });
      final context = await pump(tester);

      await tester.runAsync(() => RideExportActions(context, ride).uploadTo(ActivityService.strava));
      await tester.pump();

      expect(backend.requests, isEmpty);
      expect(find.text(l10n.ridesUploaded), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });
  }

  testWidgets('an expired session asks the rider to sign in again', (tester) async {
    final backend = _Backend();
    late PastWorkout ride;
    await tester.runAsync(() async {
      await backend.install();
      final rig = await RideRig.install(store: null);
      ride = await saveSampleRide(rig.repository);
    });
    backend.accessToken = () async => throw StateError('refresh token revoked');
    final context = await pump(tester);

    var signIns = 0;
    await tester.runAsync(
      () => RideExportActions(context, ride, signIn: (_) => signIns++).uploadTo(ActivityService.strava),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(backend.requests, isEmpty);
    expect(signIns, 1);
    expect(find.text(l10n.activitySyncSignInAgain('Strava')), findsOneWidget);
    expect(find.textContaining('StateError'), findsNothing, reason: 'no raw exception text');
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });
}
