import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Settings > "Close connections & quit app" ends with leaving the app. Flutter
/// ignores SystemNavigator.pop() on iOS, so there the row tore everything down
/// and then left the app open — a rider tapped it 13 times in 9 seconds and
/// wrote in that it doesn't work (support d103d226). On Android the pop alone
/// leaves the torn-down process running (support 01e473ca).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pops = <MethodCall>[];
  final exits = <int>[];

  setUp(() {
    pops.clear();
    exits.clear();
    NotificationRequirement.exitProcess = exits.add;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') pops.add(call);
        return null;
      },
    );
  });

  tearDown(() {
    debugHostPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  test('on iOS the process exits', () async {
    debugHostPlatformOverride = TargetPlatform.iOS;

    await NotificationRequirement.leaveApp();

    expect(exits, [0]);
  });

  // Since Android 12 a pop only moves the root activity's task to the back:
  // engine and isolate live on with the connection stopped and the Bluetooth
  // callback cleared. Reopening resumed that dead state, no scan ever started
  // again, and the rider's Click V2s, blinking right next to the phone, could
  // not connect (support 01e473ca).
  test('on Android the task goes to the back, then the process ends', () async {
    debugHostPlatformOverride = TargetPlatform.android;
    final order = <String>[];
    NotificationRequirement.exitProcess = (code) {
      exits.add(code);
      order.add('exit');
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') order.add('pop');
        return null;
      },
    );

    await NotificationRequirement.leaveApp();

    expect(order, ['pop', 'exit']);
    expect(exits, [0]);
  });
}
