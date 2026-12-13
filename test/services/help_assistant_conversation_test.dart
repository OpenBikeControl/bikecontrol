import 'package:bike_control/services/help_assistant_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

/// A chat with the assistant is kept for a week, also across a restart, so a
/// rider who comes back to it finds what was said.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late DateTime now;

  HelpAssistantConversation open() => HelpAssistantConversation.load(() => prefs, now: () => now);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 13, 10);
  });

  HelpAssistantConversation talkedTo() {
    final c = open();
    c.addTurn(const HelpAssistantTurn.rider('Click not found'));
    c.feedback[1] = HelpAssistantAnswerFeedback('turn-1')
      ..rating = HelpAssistantRating.down
      ..reasons.add(HelpAssistantReason.unclear);
    c.addTurn(const HelpAssistantTurn.assistant('Is the LED blinking?'));
    c.suggestSupport = true;
    c.escalated = true;
    c.changed();
    return c;
  }

  test('survives a restart: turns, ratings, flags and the id', () {
    final before = talkedTo();
    final after = open();
    expect(after.id, before.id);
    expect(after.turns.map((t) => (t.fromRider, t.text)), [(true, 'Click not found'), (false, 'Is the LED blinking?')]);
    expect(after.feedback[1]?.turnId, 'turn-1');
    expect(after.feedback[1]?.rating, HelpAssistantRating.down);
    expect(after.feedback[1]?.reasons, {HelpAssistantReason.unclear});
    expect(after.suggestSupport, isTrue);
    expect(after.escalated, isTrue);
  });

  test('kept when the last message is under 7 days old', () {
    talkedTo();
    now = now.add(const Duration(days: 6, hours: 23));
    expect(open().turns, hasLength(2));
  });

  test('dropped on load when the last message is older than 7 days', () {
    final before = talkedTo();
    now = now.add(const Duration(days: 7, minutes: 1));
    final after = open();
    expect(after.turns, isEmpty);
    expect(after.id, isNot(before.id));
    expect(prefs.getString(HelpAssistantConversation.storageKey), isNull);
  });

  test('dropped when the assistant opens on one that has run out meanwhile', () {
    final c = talkedTo();
    now = now.add(const Duration(days: 8));
    c.dropIfExpired();
    expect(c.turns, isEmpty);
    expect(prefs.getString(HelpAssistantConversation.storageKey), isNull);
  });

  test('the age counts from the last message, not the first', () {
    final c = talkedTo();
    now = now.add(const Duration(days: 5));
    c.addTurn(const HelpAssistantTurn.rider('Still there?'));
    c.addTurn(const HelpAssistantTurn.assistant('Yes.'));
    c.changed();
    now = now.add(const Duration(days: 5));
    expect(open().turns, hasLength(4));
  });

  test('a new chat clears the saved copy', () {
    final c = talkedTo();
    c.clear();
    expect(prefs.getString(HelpAssistantConversation.storageKey), isNull);
    expect(open().turns, isEmpty);
  });

  test('a question still on its way when the app closed is not restored', () {
    final c = talkedTo();
    c.addTurn(const HelpAssistantTurn.rider('Unanswered'));
    c.sending = true;
    c.changed();
    final after = open();
    expect(after.turns.map((t) => t.text), ['Click not found', 'Is the LED blinking?']);
    expect(after.sending, isFalse);
  });

  test('a damaged saved copy starts an empty chat', () async {
    await prefs.setString(HelpAssistantConversation.storageKey, '{not json');
    expect(open().turns, isEmpty);
  });

  test('signing out clears it; other auth events keep it', () {
    final c = talkedTo();
    c.onAuthChange(AuthChangeEvent.tokenRefreshed);
    expect(c.turns, hasLength(2));
    c.onAuthChange(AuthChangeEvent.signedOut);
    expect(c.turns, isEmpty);
    expect(prefs.getString(HelpAssistantConversation.storageKey), isNull);
  });
}
