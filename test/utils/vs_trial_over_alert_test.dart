// When the daily virtual-shifting minutes run out, the alert used to say
// what to do ("pair the trainer directly in the app") without the step that
// makes it possible: the trainer was still connected to BikeControl, so the
// trainer app couldn't take it. The alert now offers to hand it back.
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/vs_trial_copy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show LogLevel;

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await AppLocalizations.load(const Locale('en'));
  final l10n = AppLocalizations.current;

  group('vsTrialOverAlert', () {
    test('offers to let the trainer app shift and hands the trainer back when tapped', () async {
      var handBacks = 0;
      final signalled = <BaseNotification>[];
      final alert = vsTrialOverAlert(
        VsTrialCopy(l10n, ownsBase: false),
        midRide: true,
        appName: 'MyWhoosh',
        handTrainersBack: () async => ++handBacks,
        signal: signalled.add,
      );

      expect(alert.level, LogLevel.LOGLEVEL_WARNING);
      expect(alert.buttonTitle, l10n.onboardingLetAppHandleVs('MyWhoosh'));

      alert.onTap!();
      await Future<void>.delayed(Duration.zero);

      expect(handBacks, 1);
      expect(signalled.whereType<AlertNotification>().single.alertMessage, contains('MyWhoosh'));
    });

    test('says nothing more when there was no trainer to hand back', () async {
      final signalled = <BaseNotification>[];
      final alert = vsTrialOverAlert(
        VsTrialCopy(l10n, ownsBase: true),
        midRide: false,
        appName: 'Rouvy',
        handTrainersBack: () async => 0,
        signal: signalled.add,
      );

      alert.onTap!();
      await Future<void>.delayed(Duration.zero);

      expect(signalled, isEmpty);
    });

    test('without a trainer app chosen there is no button', () {
      final alert = vsTrialOverAlert(
        VsTrialCopy(l10n, ownsBase: false),
        midRide: false,
        appName: null,
        handTrainersBack: () async => 1,
        signal: (_) {},
      );

      expect(alert.onTap, isNull);
      expect(alert.buttonTitle, isNull);
    });
  });
}
