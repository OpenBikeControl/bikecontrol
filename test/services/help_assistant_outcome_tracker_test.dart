import 'package:bike_control/services/help_assistant_outcome_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime clock;
  late List<(String, DateTime)> sent;
  late bool saves;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    clock = DateTime.utc(2026, 12, 6, 10);
    sent = [];
    saves = true;
  });

  HelpAssistantOutcomeTracker tracker() => HelpAssistantOutcomeTracker(
    prefs: prefs,
    now: () => clock,
    send: (id, rodeAt) async {
      sent.add((id, rodeAt));
      return saves;
    },
  );

  test('a ride within 24 hours of the conversation is reported once', () async {
    await tracker().remember('c-1');
    final rideEnd = clock.add(const Duration(hours: 5));
    await tracker().onSuccessfulSession(rideEnd);
    expect(sent, [('c-1', rideEnd)]);

    await tracker().onSuccessfulSession(rideEnd.add(const Duration(hours: 1)));
    expect(sent, hasLength(1));
  });

  test('a ride later than 24 hours is no outcome, and the conversation is forgotten', () async {
    await tracker().remember('c-1');
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 25)));
    expect(sent, isEmpty);
    expect(prefs.getString(HelpAssistantOutcomeTracker.prefsKey), '[]');
  });

  test('the window counts from the latest question of the conversation', () async {
    await tracker().remember('c-1');
    clock = clock.add(const Duration(hours: 20));
    await tracker().remember('c-1');
    final rideEnd = clock.add(const Duration(hours: 20));
    await tracker().onSuccessfulSession(rideEnd);
    expect(sent, [('c-1', rideEnd)]);
  });

  test('every open conversation is reported', () async {
    await tracker().remember('c-1');
    await tracker().remember('c-2');
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 1)));
    expect(sent.map((s) => s.$1), ['c-1', 'c-2']);
  });

  test('a report that did not save is retried on the next ride', () async {
    await tracker().remember('c-1');
    saves = false;
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 1)));
    saves = true;
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 2)));
    expect(sent.map((s) => s.$1), ['c-1', 'c-1']);
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 3)));
    expect(sent, hasLength(2));
  });

  test('a ride that ended before the conversation does not count', () async {
    await tracker().remember('c-1');
    await tracker().onSuccessfulSession(clock.subtract(const Duration(minutes: 1)));
    expect(sent, isEmpty);
  });

  test('a broken stored list is treated as empty', () async {
    await prefs.setString(HelpAssistantOutcomeTracker.prefsKey, 'not json');
    await tracker().remember('c-1');
    await tracker().onSuccessfulSession(clock.add(const Duration(hours: 1)));
    expect(sent.map((s) => s.$1), ['c-1']);
  });
}
