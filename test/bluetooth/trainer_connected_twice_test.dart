import 'package:bike_control/bluetooth/devices/proxy/trainer_connected_twice.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/home/trainer_connected_twice_banner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

void main() {
  const notice = TrainerConnectedTwice(
    trainerId: 'kickr',
    trainerName: 'Wahoo KICKR 1EB7',
    bridgeName: 'Wahoo KICKR 1EB7 - BikeControl',
    appName: 'MyWhoosh',
  );

  setUp(() => AppLocalizations.load(const Locale('en')));

  group('trainerConnectedTwiceBody', () {
    test('is in the rider\'s language', () async {
      await AppLocalizations.load(const Locale('de'));
      expect(trainerConnectedTwiceTitle, 'Trainer doppelt verbunden');
      final body = trainerConnectedTwiceBody(notice);
      expect(body, contains('„Wahoo KICKR 1EB7 - BikeControl“'));
      expect(body, isNot(contains('BikeControl can')));
    });

    test('names the app, the trainer and the entry to pick instead', () {
      final body = trainerConnectedTwiceBody(notice);
      expect(body, contains('MyWhoosh'));
      expect(body, contains('"Wahoo KICKR 1EB7"'));
      expect(body, contains('"Wahoo KICKR 1EB7 - BikeControl"'));
    });

    test('falls back to a generic app name', () {
      const unknownApp = TrainerConnectedTwice(
        trainerId: 'kickr',
        trainerName: 'KICKR',
        bridgeName: 'KICKR - BikeControl',
        appName: null,
      );
      expect(trainerConnectedTwiceBody(unknownApp), contains('your trainer app'));
    });
  });

  group('TrainerConnectedTwiceBanner', () {
    tearDown(() => trainerConnectedTwiceNotice.value = null);

    Widget host() => const ShadcnApp(home: Scaffold(child: TrainerConnectedTwiceBanner()));

    testWidgets('stays up while the notice is set and goes when it clears', (tester) async {
      await tester.pumpWidget(host());
      expect(find.text(trainerConnectedTwiceTitle), findsNothing);

      trainerConnectedTwiceNotice.value = notice;
      await tester.pump();
      expect(find.text(trainerConnectedTwiceTitle), findsOneWidget);

      // No timeout: still there much later.
      await tester.pump(const Duration(minutes: 5));
      expect(find.text(trainerConnectedTwiceTitle), findsOneWidget);

      trainerConnectedTwiceNotice.value = null;
      await tester.pump();
      expect(find.text(trainerConnectedTwiceTitle), findsNothing);
    });
  });
}
