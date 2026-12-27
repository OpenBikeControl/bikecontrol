import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/help_assistant/assistant_suggestions.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppLocalizations l;

  setUpAll(() async {
    l = await AppLocalizations.load(const Locale('en'));
  });

  group('deviceDetailsSuggestions', () {
    test('a controller Zwift locks gets the unlock question', () {
      expect(deviceDetailsSuggestions(l, hasButtons: true, needsZwiftUnlock: true), [
        l.assistantSuggestDeviceDetails1,
        l.assistantSuggestDeviceDetails2,
        l.assistantSuggestDeviceDetails3,
      ]);
    });

    test('a controller that needs no unlock (an original Click) only gets the button questions', () {
      expect(deviceDetailsSuggestions(l, hasButtons: true, needsZwiftUnlock: false), [
        l.assistantSuggestDeviceDetails2,
        l.assistantSuggestDeviceDetails3,
      ]);
    });

    test('a sensor without buttons gets none of its own', () {
      expect(deviceDetailsSuggestions(l, hasButtons: false, needsZwiftUnlock: false), isEmpty);
    });
  });

  group('assistantSuggestionsFor', () {
    test("a screen's own suggestions replace the defaults for its id", () {
      const screen = AssistantScreenContext(id: AssistantScreenId.deviceDetails, name: 'x', suggestions: ['a', 'b']);
      expect(assistantSuggestionsFor(l, screen), ['a', 'b']);
    });

    test('empty own suggestions fall back to the general examples', () {
      const screen = AssistantScreenContext(id: AssistantScreenId.deviceDetails, name: 'x', suggestions: []);
      expect(assistantSuggestionsFor(l, screen), isNull);
    });

    test('without own suggestions the id decides', () {
      const screen = AssistantScreenContext(id: AssistantScreenId.ride, name: 'x');
      expect(assistantSuggestionsFor(l, screen), [
        l.assistantSuggestRide1,
        l.assistantSuggestRide2,
        l.assistantSuggestRide3,
      ]);
    });
  });
}
