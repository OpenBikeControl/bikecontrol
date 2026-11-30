// While BikeControl is in front, its accessibility service takes every key of
// an external keyboard or remote, so new keys can be assigned. A Bluetooth
// keyboard must still type into BikeControl's own text fields (support chat,
// login): the service is told while one has focus.
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const plugin = 'dev.flutter.pigeon.accessibility.';
  late List<bool> focusReports;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    focusReports = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final method in ['setHandledKeys', 'setIgnoredHidDevices', 'setTextInputFocused', 'hasPermission']) {
      messenger.setMockMessageHandler('${plugin}Accessibility.$method', (message) async {
        final args = const StandardMessageCodec().decodeMessage(message) as List<Object?>?;
        if (method == 'setTextInputFocused') focusReports.add(args!.single! as bool);
        return const StandardMessageCodec().encodeMessage(<Object?>[method == 'hasPermission' ? true : null]);
      });
    }
    messenger.setMockMessageHandler('${plugin}EventChannelMethods.hidKeyPressed', (message) async {
      return const StandardMethodCodec().encodeSuccessEnvelope(null);
    });
    debugHostPlatformOverride = TargetPlatform.android;
    core.actionHandler = StubActions();
  });

  tearDown(() {
    core.actionHandler.cleanup();
    debugHostPlatformOverride = null;
  });

  testWidgets('the service hears when a text field has focus', (tester) async {
    core.actionHandler.init(null);
    final field = FocusNode();
    final button = FocusNode();
    addTearDown(field.dispose);
    addTearDown(button.dispose);
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Column(
            children: [
              EditableText(
                controller: controller,
                focusNode: field,
                style: const TextStyle(),
                cursorColor: const Color(0xFF000000),
                backgroundCursorColor: const Color(0xFF000000),
              ),
              Focus(focusNode: button, child: const SizedBox(width: 10, height: 10)),
            ],
          ),
        ),
      ),
    );

    field.requestFocus();
    await tester.pump();
    expect(focusReports.last, isTrue);

    button.requestFocus();
    await tester.pump();
    expect(focusReports.last, isFalse, reason: 'keys go back to assigning once the field lost focus');
  });
}
