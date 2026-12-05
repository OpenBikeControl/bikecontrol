import 'package:bike_control/utils/safari_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bike_control/safari_extension');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SafariExtension.debugIsMacOS = true;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    SafariExtension.debugIsMacOS = null;
  });

  void answer(Object? Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return handler(call);
    });
  }

  test('reports whether Safari has the extension turned on', () async {
    answer((_) => true);
    expect(await SafariExtension.isEnabled(), isTrue);

    answer((_) => false);
    expect(await SafariExtension.isEnabled(), isFalse);
    expect(calls, ['isEnabled', 'isEnabled']);
  });

  test('counts as off when Safari cannot tell', () async {
    answer((_) => throw PlatformException(code: 'state', message: 'no such extension'));
    expect(await SafariExtension.isEnabled(), isFalse);
  });

  test('opens the extension in Safari settings', () async {
    answer((_) => null);
    await SafariExtension.openSettings();
    expect(calls, ['openSettings']);
  });

  test('stays off the channel outside macOS', () async {
    SafariExtension.debugIsMacOS = false;
    answer((_) => true);
    expect(SafariExtension.isAvailable, isFalse);
    expect(await SafariExtension.isEnabled(), isFalse);
    await SafariExtension.openSettings();
    expect(calls, isEmpty);
  });
}
