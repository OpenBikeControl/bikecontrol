import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/media_key_handler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iOS can refuse the audio session when detection is switched on, for example
/// when the app starts in the background. Volume presses then stay unseen until
/// the listener is registered again.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const volumeEvents = EventChannel('com.yosemiteyss.flutter_volume_controller/event');
  const volumeMethods = MethodChannel('com.yosemiteyss.flutter_volume_controller/method');
  const mediaKeys = MethodChannel('media_key_detector');

  late MediaKeyHandler handler;
  late bool sessionRefused;
  late int registrations;
  late int restoredSessions;
  late List<FlutterErrorDetails> reported;
  MockStreamHandlerEventSink? volume;
  FlutterExceptionHandler? originalOnError;

  setUp(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();

    debugHostPlatformOverride = TargetPlatform.iOS;
    sessionRefused = false;
    registrations = 0;
    restoredSessions = 0;
    volume = null;

    // A refused registration only reaches FlutterError, never the stream.
    reported = [];
    originalOnError = FlutterError.onError;
    FlutterError.onError = reported.add;

    messenger.setMockStreamHandler(
      volumeEvents,
      MockStreamHandler.inline(
        onListen: (_, events) {
          registrations++;
          if (sessionRefused) {
            throw PlatformException(code: '1004', message: 'Failed to register volume listener');
          }
          volume = events;
          events.success('0.5');
        },
        onCancel: (_) => volume = null,
      ),
    );
    messenger.setMockMethodCallHandler(volumeMethods, (call) async {
      if (call.method != 'getVolume') return null;
      if (sessionRefused) throw PlatformException(code: '1001', message: 'Failed to get volume');
      return '0.5';
    });
    messenger.setMockMethodCallHandler(mediaKeys, (_) async => null);

    handler = MediaKeyHandler(restoreAudioSession: () async => restoredSessions++)..initialize();
  });

  tearDown(() async {
    handler.isMediaKeyDetectionEnabled.value = false;
    await pumpEventQueue();
    core.connection.devices.clear();
    FlutterError.onError = originalOnError;
    debugHostPlatformOverride = null;
    messenger.setMockStreamHandler(volumeEvents, null);
    messenger.setMockMethodCallHandler(volumeMethods, null);
    messenger.setMockMethodCallHandler(mediaKeys, null);
    FlutterVolumeController.removeListener();
  });

  Future<void> enable() async {
    handler.isMediaKeyDetectionEnabled.value = true;
    await pumpEventQueue();
  }

  Future<void> resume() async {
    await handler.onAppResumed();
    await pumpEventQueue();
  }

  List<String> pressedButtons() => [
    for (final device in core.connection.controllerDevices.whereType<HidDevice>())
      for (final button in device.availableButtons) button.name,
  ];

  test('volume presses are seen again after a refused registration', () async {
    sessionRefused = true;
    await enable();
    expect(reported, hasLength(1));
    expect(volume, isNull);

    sessionRefused = false;
    await resume();
    volume!.success('0.6');
    await pumpEventQueue();

    expect(pressedButtons(), ['volumeUp']);
  });

  test('keeps trying on every return to the app until it works', () async {
    sessionRefused = true;
    await enable();
    await resume();
    expect(volume, isNull);

    sessionRefused = false;
    await resume();
    expect(volume, isNotNull);
  });

  test('restores the background audio session after a retry only', () async {
    sessionRefused = true;
    await enable();
    expect(restoredSessions, 0);

    sessionRefused = false;
    await resume();
    expect(restoredSessions, 1);

    volume!.success('0.6');
    await resume();
    expect(restoredSessions, 1);
  });

  test('a working listener is left alone', () async {
    await enable();
    await resume();

    expect(registrations, 1);
    expect(restoredSessions, 0);
  });

  test('a resume while the first registration is still running does not register twice', () async {
    handler.isMediaKeyDetectionEnabled.value = true;
    await resume();

    expect(registrations, 1);
  });

  test('two resumes in a row retry once', () async {
    sessionRefused = true;
    await enable();

    sessionRefused = false;
    await Future.wait([handler.onAppResumed(), handler.onAppResumed()]);
    await pumpEventQueue();

    expect(registrations, 2);
  });

  test('nothing is registered while detection is off', () async {
    await resume();
    expect(registrations, 0);

    sessionRefused = true;
    await enable();
    handler.isMediaKeyDetectionEnabled.value = false;
    sessionRefused = false;
    await resume();
    expect(registrations, 1);
  });
}
