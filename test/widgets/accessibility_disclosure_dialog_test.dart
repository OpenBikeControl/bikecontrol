// The accessibility disclosure has to describe what the service does in the
// rider's setup. With the trainer app on another device it only reads the
// keys of remotes, keyboards and gamepads; no touch gestures are sent.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/widgets/accessibility_disclosure_dialog.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  Future<void> pump(WidgetTester tester, {required bool keysOnly}) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [
          ...ShadcnLocalizations.localizationsDelegates,
          OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        theme: BkTheme.build(Brightness.light),
        home: Scaffold(
          child: AccessibilityDisclosureDialog(keysOnly: keysOnly, onAccept: () {}, onDeny: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool shows(String text) => find.textContaining(text.replaceAll('• ', '')).evaluate().isNotEmpty;

  testWidgets('other device: only key capture, no touch gestures', (tester) async {
    await pump(tester, keysOnly: true);
    final l10n = AppLocalizations.current;

    expect(shows(l10n.accessibilityReasonKeys), isTrue);
    expect(shows(l10n.accessibilityUsageKeys), isTrue);
    expect(shows(l10n.accessibilityDisclaimerKeys), isTrue);
    expect(shows(l10n.accessibilityReasonTouch), isFalse);
    expect(shows(l10n.accessibilityUsageGestures), isFalse);
    expect(shows(l10n.accessibilityDisclaimer), isFalse);
  });

  testWidgets('this device: touch control plus key capture', (tester) async {
    await pump(tester, keysOnly: false);
    final l10n = AppLocalizations.current;

    expect(shows(l10n.accessibilityReasonTouch), isTrue);
    expect(shows(l10n.accessibilityUsageGestures), isTrue);
    expect(shows(l10n.accessibilityDisclaimer), isTrue);
    expect(shows(l10n.accessibilityReasonKeys), isTrue);
    expect(shows(l10n.accessibilityDisclaimerKeys), isFalse);
  });
}
