import 'dart:convert';

import 'package:bike_control/services/overlay/desktop_overlay_controller.dart';
import 'package:bike_control/services/overlay/desktop_overlay_window.dart';
import 'package:bike_control/services/overlay/overlay_display_placement.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// The overlay window's engine can't read the displays on Windows (no
/// screen_retriever there), so main reads them and hands them over: when it
/// opens the overlay and again on every display change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windows = MethodChannel('com.coditas.multi_window_native/pluginChannel');
  const screens = MethodChannel('dev.leanflutter.plugins/screen_retriever');
  const screenEvents = EventChannel('dev.leanflutter.plugins/screen_retriever_event');
  const laptop = Rect.fromLTWH(0, 25, 1512, 920);
  const external = Rect.fromLTWH(1512, 0, 2560, 1440);

  late List<MethodCall> windowCalls;
  late List<Rect> connected;
  MockStreamHandlerEventSink? screenEventSink;

  Map<String, Object?> display(Rect r) => {
    'id': '${r.left}',
    'name': 'display',
    'size': {'width': r.width, 'height': r.height},
    'visiblePosition': {'dx': r.left, 'dy': r.top},
    'visibleSize': {'width': r.width, 'height': r.height},
  };

  // screen_retriever subscribes to display events once per app, on its first
  // listener, and keeps that subscription: one stream for the whole file.
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      screenEvents,
      MockStreamHandler.inline(onListen: (_, sink) => screenEventSink = sink),
    );
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(screenEvents, null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    windowCalls = [];
    connected = [laptop, external];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(windows, (call) async {
      windowCalls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(
      screens,
      (call) async => {
        'displays': [for (final r in connected) display(r)],
      },
    );
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(windows, null);
    messenger.setMockMethodCallHandler(screens, null);
  });

  FitnessBikeDefinition makeDefinition() => FitnessBikeDefinition(
    connectedDevice: BleDevice(
      deviceId: 'trainer',
      name: 'Trainer',
      services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID],
    ),
    connectedDeviceServices: [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])],
    data: ValueNotifier(''),
  );

  test('the overlay opens with the displays main sees', () async {
    final controller = DesktopOverlayController();
    final def = makeDefinition();
    await controller.show(def, {OverlayField.power}, liveDef: ValueNotifier(def));

    final create = windowCalls.firstWhere((c) => c.method == 'createWindow');
    final argsJson = (create.arguments as Map)['argsJson'] as String;
    expect(decodeOverlayLaunchArgs([argsJson]).displays, const [laptop, external]);
    await controller.hide();
  });

  test('a display change while the overlay is open sends it the new displays', () async {
    final controller = DesktopOverlayController();
    final def = makeDefinition();
    await controller.show(def, {OverlayField.power}, liveDef: ValueNotifier(def));
    await pumpEventQueue();

    connected = [laptop];
    screenEventSink!.success({'type': 'display-removed'});
    await pumpEventQueue();

    final sent = windowCalls.where((c) => c.method == kOverlayDisplaysMethod).toList();
    expect(sent, hasLength(1));
    final payload = jsonDecode(sent.single.arguments as String) as Map<String, dynamic>;
    expect(decodeDisplayRects(payload['displays']), const [laptop]);
    await controller.hide();
  });

  test('no display changes are sent once the overlay is hidden', () async {
    final controller = DesktopOverlayController();
    final def = makeDefinition();
    await controller.show(def, {OverlayField.power}, liveDef: ValueNotifier(def));
    await pumpEventQueue();
    await controller.hide();

    screenEventSink!.success({'type': 'display-removed'});
    await pumpEventQueue();

    expect(windowCalls.where((c) => c.method == kOverlayDisplaysMethod), isEmpty);
  });
}
