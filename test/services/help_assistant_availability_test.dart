import 'dart:async';
import 'dart:io';

import 'package:bike_control/services/help_assistant_availability.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SharedPreferences> prefs([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  HelpAssistantAvailability availability(FutureOr<bool?> Function() answer) =>
      HelpAssistantAvailability(fetch: () async => answer(), interval: const Duration(hours: 1));

  test('shown before start, so widgets outside the running app keep it', () {
    expect(HelpAssistantAvailability(fetch: () async => true).available.value, isTrue);
  });

  test('a fresh install hides it until the server says it is on', () async {
    final gate = Completer<bool?>();
    final a = HelpAssistantAvailability(fetch: () => gate.future);
    addTearDown(a.dispose);
    a.start(await prefs());
    expect(a.available.value, isFalse);

    gate.complete(true);
    await a.refresh();
    expect(a.available.value, isTrue);
  });

  test('the remembered answer is used at launch', () async {
    final gate = Completer<bool?>();
    final a = HelpAssistantAvailability(fetch: () => gate.future);
    addTearDown(a.dispose);
    a.start(await prefs({HelpAssistantAvailability.prefsKey: true}));
    expect(a.available.value, isTrue);
    gate.complete(true);
  });

  test('switched off on the server: hidden and remembered', () async {
    final p = await prefs({HelpAssistantAvailability.prefsKey: true});
    final a = availability(() => false);
    addTearDown(a.dispose);
    a.start(p);
    await a.refresh();
    expect(a.available.value, isFalse);
    expect(p.getBool(HelpAssistantAvailability.prefsKey), isFalse);
  });

  test('a missing switch means on', () async {
    final a = availability(() => null);
    addTearDown(a.dispose);
    a.start(await prefs());
    await a.refresh();
    expect(a.available.value, isTrue);
  });

  test('offline keeps the last answer', () async {
    var offline = false;
    var on = true;
    final a = availability(() => offline ? throw const SocketException('offline') : on);
    addTearDown(a.dispose);
    a.start(await prefs());
    await a.refresh();
    expect(a.available.value, isTrue);

    offline = true;
    on = false;
    await a.refresh();
    expect(a.available.value, isTrue, reason: 'no answer is not an answer');
  });

  test('turned back on at the next check', () async {
    var on = false;
    final a = availability(() => on);
    addTearDown(a.dispose);
    a.start(await prefs());
    await a.refresh();
    expect(a.available.value, isFalse);
    on = true;
    await a.refresh();
    expect(a.available.value, isTrue);
  });

  test('markUnavailable hides it now and remembers it', () async {
    final p = await prefs({HelpAssistantAvailability.prefsKey: true});
    final gate = Completer<bool?>();
    final a = HelpAssistantAvailability(fetch: () => gate.future);
    addTearDown(a.dispose);
    a.start(p);
    a.markUnavailable();
    expect(a.available.value, isFalse);
    expect(p.getBool(HelpAssistantAvailability.prefsKey), isFalse);
    gate.complete(false);
  });

  group('readSwitchRow', () {
    final now = DateTime.utc(2026, 12, 6, 20);

    test('on, off and missing', () {
      expect(HelpAssistantAvailability.readSwitchRow({'enabled': true}, now), isTrue);
      expect(HelpAssistantAvailability.readSwitchRow({'enabled': false}, now), isFalse);
      expect(HelpAssistantAvailability.readSwitchRow(null, now), isNull);
      expect(HelpAssistantAvailability.readSwitchRow({'enabled': 'yes'}, now), isNull);
    });

    test('paused by the daily budget until a future time: off', () {
      final row = {'enabled': true, 'paused_until': '2026-12-07T00:00:00+00:00'};
      expect(HelpAssistantAvailability.readSwitchRow(row, now), isFalse);
    });

    test('a pause that has run out, or none: on', () {
      expect(
        HelpAssistantAvailability.readSwitchRow({'enabled': true, 'paused_until': '2026-12-06T00:00:00+00:00'}, now),
        isTrue,
      );
      expect(HelpAssistantAvailability.readSwitchRow({'enabled': true, 'paused_until': null}, now), isTrue);
      expect(HelpAssistantAvailability.readSwitchRow({'enabled': true, 'paused_until': 'garbage'}, now), isTrue);
    });
  });
}
