// Touch gestures through the accessibility service need the full disclosure
// (Google Play). A rider who only accepted the keys-only one, for the trainer
// app on another device, gets no gesture.
import 'package:accessibility/accessibility.dart' show WindowEvent;
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/settings/settings.dart' show AccessibilityDisclosure;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_platform_output.dart';
import '../../widget_snapshot.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = PlatformOutput();
  setUpAll(ensureSnapshotAppState);

  setUp(() {
    output.install();
    output.performed.clear();
    debugHostPlatformOverride = TargetPlatform.android;
    core.local.isStarted.value = true;
    core.local.isConnected.value = true;
  });

  tearDown(() async {
    core.local.isStarted.value = false;
    core.local.isConnected.value = false;
    debugHostPlatformOverride = null;
    await core.settings.reset();
  });

  Future<ActionResult> tap(AccessibilityDisclosure disclosure) async {
    core.settings.setAccessibilityDisclosure(disclosure);
    core.settings.setLocalEnabled(true);
    final button = ControllerButton('KEYCODE_MEDIA_NEXT');
    final app = CustomApp(profileName: 'Touch');
    final actions = AndroidActions()..supportedApp = app;
    core.actionHandler = actions;
    app.setKey(button, physicalKey: null, logicalKey: null, touchPosition: const Offset(50, 50));
    actions.windowInfo = WindowEvent(packageName: 'trainer', left: 0, right: 1000, top: 0, bottom: 2000);
    return actions.performAction(button, isKeyDown: true, isKeyUp: true);
  }

  test('keys-only consent: no touch is sent', () async {
    final result = await tap(AccessibilityDisclosure.keysOnly);
    expect(output.performed.where((p) => p.startsWith('touch')), isEmpty);
    expect(result, isA<Error>());
    expect(result.message, AppLocalizations.current.accessibilityGesturesNeedConsent);
  });

  test('full consent: the touch is sent', () async {
    final result = await tap(AccessibilityDisclosure.full);
    expect(result, isA<Success>());
    expect(output.performed.where((p) => p.startsWith('touch')), hasLength(1));
  });
}
