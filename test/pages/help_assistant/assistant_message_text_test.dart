import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseAssistantMessage', () {
    test('a cause, numbered steps and a question become their own blocks', () {
      final blocks = parseAssistantMessage(
        'Your log shows the Click is asleep.\n\n1. Press a button.\n2. Tap **Connect**.\n\nDid that work?',
      );
      expect(blocks.map((b) => b.kind), [
        AssistantBlockKind.paragraph,
        AssistantBlockKind.numbered,
        AssistantBlockKind.numbered,
        AssistantBlockKind.paragraph,
      ]);
      expect(blocks[1].marker, '1.');
      expect(blocks[2].spans, const [AssistantSpan('Tap '), AssistantSpan('Connect', bold: true), AssistantSpan('.')]);
      expect(blocks[2].startsGroup(blocks[1]), isFalse, reason: 'list items sit close together');
      expect(blocks[3].startsGroup(blocks[2]), isTrue);
    });

    test('steps straight after a sentence, without a blank line, are still a list', () {
      final blocks = parseAssistantMessage('Do this:\n1. One\n2. Two\n- a bullet');
      expect(blocks.map((b) => b.kind), [
        AssistantBlockKind.paragraph,
        AssistantBlockKind.numbered,
        AssistantBlockKind.numbered,
        AssistantBlockKind.bullet,
      ]);
    });

    test('a heading reads as a bold paragraph', () {
      final blocks = parseAssistantMessage('## Fix\nText');
      expect(blocks.first.spans, const [AssistantSpan('Fix', bold: true)]);
    });
  });

  group('parseAssistantInline', () {
    test('markdown links and bare URLs are links; trailing punctuation is not part of the URL', () {
      expect(parseAssistantInline('See [the guide](https://bikecontrol.app/x) or https://bikecontrol.app/y.'), const [
        AssistantSpan('See '),
        AssistantSpan('the guide', url: 'https://bikecontrol.app/x'),
        AssistantSpan(' or '),
        AssistantSpan('https://bikecontrol.app/y', url: 'https://bikecontrol.app/y'),
        AssistantSpan('.'),
      ]);
    });

    test('app links to known screens stay links, unknown ones and other schemes become text', () {
      expect(parseAssistantInline('[Geräte](bikecontrol://app/devices)'), const [
        AssistantSpan('Geräte', url: 'bikecontrol://app/devices'),
      ]);
      expect(parseAssistantInline('[Shop](bikecontrol://app/shop)'), const [AssistantSpan('Shop')]);
      // Not one of the app's screens: the deep-link handler never sees it.
      expect(parseAssistantInline('[Settings](bikecontrol://settings)'), const [AssistantSpan('Settings')]);
      expect(parseAssistantInline('[tap](bikecontrol://login/#access_token=x)'), const [AssistantSpan('tap')]);
      expect(parseAssistantInline('[x](javascript:alert)'), const [AssistantSpan('x')]);
    });

    test('a bold link is a bold link', () {
      expect(parseAssistantInline('**[Ride](bikecontrol://app/ride)**'), const [
        AssistantSpan('Ride', bold: true, url: 'bikecontrol://app/ride'),
      ]);
    });
  });

  test('AssistantAppLink parses only its own screens', () {
    expect(AssistantAppLink.parse('bikecontrol://app/trainer-connection'), AssistantAppLink.trainerConnection);
    expect(AssistantAppLink.parse('bikecontrol://app/devices/'), AssistantAppLink.devices);
    expect(AssistantAppLink.parse('bikecontrol://login/'), isNull);
  });

  test('actions are links that do something, tabs only go somewhere', () {
    expect(AssistantAppLink.parse('bikecontrol://app/device-setup'), AssistantAppLink.deviceSetup);
    expect(AssistantAppLink.parse('bikecontrol://app/click-v2-setup'), AssistantAppLink.clickV2Setup);
    expect(AssistantAppLink.parse('bikecontrol://app/plan-account'), AssistantAppLink.planAccount);
    expect(AssistantAppLink.parse('bikecontrol://app/setup-guide'), AssistantAppLink.setupGuide);
    expect(AssistantAppLink.deviceSetup.isAction, isTrue);
    expect(AssistantAppLink.networkCheck.isAction, isTrue);
    expect(AssistantAppLink.devices.isAction, isFalse);
  });

  test('an answer offers each action once, in order, under its own label', () {
    const text =
        '1. Open [Devices](bikecontrol://app/devices) and tap [Set up again](bikecontrol://app/click-v2-setup).\n'
        '2. Or [Unlock now](bikecontrol://app/device-setup), then [set it up again](bikecontrol://app/click-v2-setup).\n'
        '3. [Bogus](bikecontrol://app/nowhere)';
    expect(assistantActions(text), [
      ('Set up again', AssistantAppLink.clickV2Setup),
      ('Unlock now', AssistantAppLink.deviceSetup),
    ]);
  });
}
