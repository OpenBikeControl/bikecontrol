import 'dart:async';

import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/help_assistant/assistant_message_text.dart';
import 'package:bike_control/pages/help_assistant/help_assistant_page.dart';
import 'package:bike_control/pages/unlock.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/help_assistant_service.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show propPrefs;
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;
import 'package:universal_ble/universal_ble.dart' show BleDevice;

class _FakeService implements HelpAssistantService {
  final List<List<HelpAssistantTurn>> calls = [];
  final List<bool> shared = [];
  final List<FutureOr<HelpAssistantReply> Function()> replies = [];
  int prefetches = 0;
  final List<(String, HelpAssistantRating, List<HelpAssistantReason>)> ratings = [];
  int escalations = 0;

  @override
  String get entryPoint => 'help_center';

  @override
  AssistantScreenContext? screen;

  @override
  String conversationId = 'unset';

  /// The conversation id each question went out under.
  final List<String> conversationIdsAsked = [];

  /// The screen each question went out with.
  final List<AssistantScreenContext?> screensAsked = [];

  @override
  void prefetchDiagnostics() => prefetches++;

  Map<String, dynamic> setup = const {'platform': 'android', 'trainer_app': 'MyWhoosh'};
  String? log = 'Status: Pro\nZwift Click connected';

  @override
  Future<Map<String, dynamic>> setupContext() async => setup;

  @override
  Future<Map<String, dynamic>> requestPreview(List<HelpAssistantTurn> conversation) async => {
    'messages': [for (final t in conversation) t.toJson()],
    'context': setup,
    'conversation_id': 'conversation-1',
    'entry_point': entryPoint,
  };

  @override
  Future<String?> diagnosticsPreview() async => log;

  @override
  Future<void> rate(String turnId, HelpAssistantRating rating, {Set<HelpAssistantReason> reasons = const {}}) async =>
      ratings.add((turnId, rating, HelpAssistantReason.values.where(reasons.contains).toList()));

  @override
  Future<void> reportEscalation() async => escalations++;

  @override
  Future<bool> reportOutcome(String conversationId, DateTime rodeAt) async => true;

  @override
  Future<HelpAssistantReply> ask(List<HelpAssistantTurn> conversation, {bool shareDiagnostics = false}) async {
    calls.add(conversation);
    conversationIdsAsked.add(conversationId);
    shared.add(shareDiagnostics);
    screensAsked.add(screen);
    return replies.removeAt(0)();
  }
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final l = await AppLocalizations.load(const Locale('en'));

  setUp(() async {
    // The disclaimer banner has its own test; the rest start with it closed.
    SharedPreferences.setMockInitialValues({HelpAssistantPage.disclaimerDismissedKey: true});
    core.settings.prefs = await SharedPreferences.getInstance();
    HelpAssistantConversation.debugResetShared();
  });

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: page,
      ),
    );
  }

  /// The app-log words in the share switch's label open "What's sent".
  Future<void> openWhatsSent(WidgetTester tester) async {
    final (_, link, _) = splitLinkText(l.helpAssistantShareLogLinked);
    await tester.tapOnText(find.textRange.ofSubstring(link));
  }

  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('help-assistant-field')), text);
    await tester.tap(find.byIcon(LucideIcons.send));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the answer and sends the whole conversation on follow-ups', (tester) async {
    final service = _FakeService()
      ..replies.add(() => const HelpAssistantReply(text: 'Is the LED blinking?', suggestSupport: false))
      ..replies.add(() => const HelpAssistantReply(text: 'Hold the button for 3 s.', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));

    expect(find.text(l.helpAssistantIntro), findsOneWidget);
    await ask(tester, 'Click not found');
    expect(find.text('Is the LED blinking?'), findsOneWidget);
    expect(find.text(l.helpAssistantExample1), findsNothing, reason: 'examples only before the first question');

    await ask(tester, 'No');
    expect(find.text('Hold the button for 3 s.'), findsOneWidget);
    expect(service.calls.last.map((t) => (t.fromRider, t.text)), [
      (true, 'Click not found'),
      (false, 'Is the LED blinking?'),
      (true, 'No'),
    ]);
    expect(find.byKey(const ValueKey('help-assistant-contact-support')), findsNothing);
  });

  testWidgets('a prefilled question waits in the field until the rider sends it', (tester) async {
    final service = _FakeService()..replies.add(() => const HelpAssistantReply(text: 'Answer', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service, initialQuestion: "My controller isn't found"));
    await tester.pump();

    final field = find.descendant(
      of: find.byKey(const ValueKey('help-assistant-field')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).controller.text, "My controller isn't found");
    expect(service.calls, isEmpty, reason: 'the rider reads and edits it first');

    await tester.tap(find.byIcon(LucideIcons.send));
    await tester.pumpAndSettle();
    expect(service.calls.single.single.text, "My controller isn't found");
  });

  testWidgets('an example question is sent when tapped', (tester) async {
    final service = _FakeService()..replies.add(() => const HelpAssistantReply(text: 'Answer', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));

    await tester.tap(find.text(l.helpAssistantExample2));
    await tester.pumpAndSettle();
    expect(service.calls.single.single.text, l.helpAssistantExample2);
  });

  testWidgets('offers support with the first question when the assistant suggests it', (tester) async {
    final service = _FakeService()
      ..replies.add(() => const HelpAssistantReply(text: 'Please contact support.', suggestSupport: true));
    String? handedOver;
    await pump(tester, HelpAssistantPage(service: service, onContactSupport: (_, q) => handedOver = q));

    await ask(tester, 'My refund?');
    await tester.tap(find.byKey(const ValueKey('help-assistant-contact-support')));
    expect(handedOver, 'My refund?');
  });

  testWidgets('a failed request puts the question back for a retry', (tester) async {
    final service = _FakeService()
      ..replies.add(() => throw const HelpAssistantException('down'))
      ..replies.add(() => const HelpAssistantReply(text: 'Back again', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));

    await ask(tester, 'Hello');
    expect(find.text(l.helpAssistantError), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Hello'), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.send));
    await tester.pumpAndSettle();
    expect(find.text('Back again'), findsOneWidget);
    expect(find.text(l.helpAssistantError), findsNothing);
    expect(service.calls.last.map((t) => t.text), ['Hello'], reason: 'the failed question is not sent twice');
  });

  testWidgets('switched off on the server: hides the assistant and hands over to Jonas', (tester) async {
    addTearDown(() => core.helpAssistantAvailability.available.value = true);
    final service = _FakeService()..replies.add(() => throw const HelpAssistantUnavailableException());
    await pump(tester, HelpAssistantPage(service: service));

    await ask(tester, 'Hello');
    expect(find.byKey(const ValueKey('help-assistant-unavailable')), findsOneWidget);
    expect(find.text(l.helpAssistantUnavailable), findsOneWidget);
    expect(find.text(l.helpAssistantError), findsNothing);
    expect(find.byKey(const ValueKey('help-assistant-contact-support')), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Hello'), findsOneWidget, reason: 'the question is kept');
    expect(core.helpAssistantAvailability.available.value, isFalse);
  });

  testWidgets('switched off on the server: the unanswered question goes along to support', (tester) async {
    addTearDown(() => core.helpAssistantAvailability.available.value = true);
    final service = _FakeService()..replies.add(() => throw const HelpAssistantUnavailableException());
    String? handedOver;
    await pump(tester, HelpAssistantPage(service: service, onContactSupport: (_, q) => handedOver = q));

    await ask(tester, 'Hello');
    await tester.tap(find.byKey(const ValueKey('help-assistant-contact-support')));
    expect(handedOver, 'Hello');
  });

  testWidgets('shares the log by default and not after the rider turns it off', (tester) async {
    final service = _FakeService()
      ..replies.add(() => const HelpAssistantReply(text: 'One', suggestSupport: false))
      ..replies.add(() => const HelpAssistantReply(text: 'Two', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));
    expect(service.prefetches, 1);

    await ask(tester, 'First');
    await tester.tap(find.byKey(const ValueKey('help-assistant-share-log')));
    await tester.pumpAndSettle();
    await ask(tester, 'Second');
    expect(service.shared, [true, false]);
  });

  testWidgets('"See what\'s sent" shows the setup, the exact log and the raw payload', (tester) async {
    await pump(tester, HelpAssistantPage(service: _FakeService()));

    await openWhatsSent(tester);
    await tester.pumpAndSettle();
    expect(find.text(l.helpAssistantSentTitle), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('MyWhoosh'), findsOneWidget);
    expect(find.text(l.helpAssistantSentLogPrivacy), findsOneWidget);
    expect(find.textContaining('Zwift Click connected'), findsNothing, reason: 'the log opens on request');

    await tester.ensureVisible(find.byKey(const ValueKey('help-assistant-whats-sent-show-log')));
    await tester.tap(find.byKey(const ValueKey('help-assistant-whats-sent-show-log')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Zwift Click connected'), findsOneWidget);

    await tester.ensureVisible(find.text(l.helpAssistantSentShowRaw));
    await tester.tap(find.text(l.helpAssistantSentShowRaw));
    await tester.pumpAndSettle();
    expect(find.textContaining('"trainer_app": "MyWhoosh"'), findsOneWidget);
  });

  testWidgets('the raw view is the whole request: the chat so far, its ID and the entry point', (tester) async {
    final service = _FakeService()..replies.add(() => const HelpAssistantReply(text: 'One', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));
    await ask(tester, 'My Click is not found');

    await openWhatsSent(tester);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('help-assistant-whats-sent-show-raw')));
    await tester.tap(find.byKey(const ValueKey('help-assistant-whats-sent-show-raw')));
    await tester.pumpAndSettle();

    for (final part in [
      '"conversation_id": "conversation-1"',
      '"entry_point": "help_center"',
      '"content": "My Click is not found"',
      '"content": "One"',
      '"trainer_app": "MyWhoosh"',
    ]) {
      expect(find.textContaining(part), findsOneWidget, reason: part);
    }
  });

  testWidgets('the summary says only whether Pro is active, as the setup does', (tester) async {
    final service = _FakeService()..setup = const {'platform': 'android', 'is_pro': false};
    await pump(tester, HelpAssistantPage(service: service));

    await openWhatsSent(tester);
    await tester.pumpAndSettle();
    expect(find.text(l.fullVersion), findsNothing, reason: 'the setup does not say which plan a rider without Pro has');
    expect(find.text('Pro'), findsOneWidget);
    expect(find.text(l.no), findsOneWidget);
  });

  testWidgets('the sheet follows the share switch and can turn it back on', (tester) async {
    final service = _FakeService()..replies.add(() => const HelpAssistantReply(text: 'One', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));
    await tester.tap(find.byKey(const ValueKey('help-assistant-share-log')));
    await tester.pumpAndSettle();

    await openWhatsSent(tester);
    await tester.pumpAndSettle();
    expect(find.text(l.helpAssistantSentLogOff), findsOneWidget);
    expect(find.byKey(const ValueKey('help-assistant-whats-sent-show-log')), findsNothing);
    expect(find.text('MyWhoosh'), findsOneWidget, reason: 'the setup is always sent');

    await tester.ensureVisible(find.byKey(const ValueKey('help-assistant-whats-sent-share-log')));
    await tester.tap(find.byKey(const ValueKey('help-assistant-whats-sent-share-log')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-assistant-whats-sent-show-log')), findsOneWidget);
    await tester.tap(find.text(l.done));
    await tester.pumpAndSettle();

    await ask(tester, 'Hi');
    expect(service.shared, [true]);
  });

  const rated = HelpAssistantReply(text: 'Pair the BikeControl entry.', suggestSupport: false, turnId: 't-1');

  testWidgets('"Ask Jonas instead" is there from the start and hands over to support', (tester) async {
    String? handedOver;
    await pump(tester, HelpAssistantPage(service: _FakeService(), onContactSupport: (_, q) => handedOver = q));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('help-assistant-ask-jonas')));
    await tester.pump();
    expect(handedOver, '', reason: 'nothing asked yet, nothing to prefill');
  });

  testWidgets('links in an answer open the page, or the screen in the app', (tester) async {
    final urls = <String>[];
    final screens = <AssistantAppLink>[];
    final service = _FakeService()
      ..replies.add(
        () => const HelpAssistantReply(
          text: 'Open [Devices](bikecontrol://app/devices).\n\nMore: https://bikecontrol.app/blog/x.',
          suggestSupport: false,
        ),
      );
    await pump(tester, HelpAssistantPage(service: service, onOpenUrl: urls.add, onOpenAppLink: screens.add));
    await ask(tester, 'Buttons?');

    await tester.tapOnText(find.textRange.ofSubstring('Devices'));
    await tester.tapOnText(find.textRange.ofSubstring('https://bikecontrol.app/blog/x'));
    expect(screens, [AssistantAppLink.devices]);
    expect(urls, ['https://bikecontrol.app/blog/x'], reason: 'the full stop ends the sentence, not the URL');
  });

  testWidgets('an action in an answer is also a button under it', (tester) async {
    final screens = <AssistantAppLink>[];
    final service = _FakeService()
      ..replies.add(
        () => const HelpAssistantReply(
          text: 'Your left side is locked.\n\n1. Tap [Unlock now](bikecontrol://app/device-setup).',
          suggestSupport: false,
        ),
      );
    await pump(tester, HelpAssistantPage(service: service, onOpenAppLink: screens.add));
    await ask(tester, 'Left side dead');

    final button = find.byKey(const ValueKey('help-assistant-action-device-setup'));
    expect(button, findsOneWidget);
    expect(find.descendant(of: button, matching: find.text('Unlock now')), findsOneWidget);
    await tester.tap(button);
    expect(screens, [AssistantAppLink.deviceSetup]);
  });

  // The drawer is hosted by the page's own Scaffold: opened from a context above
  // it, every tap died on a null check and nothing appeared.
  for (final (name, tapLink) in <(String, Future<void> Function(WidgetTester))>[
    ('link', (tester) => tester.tapOnText(find.textRange.ofSubstring('Unlock now').first)),
    ('button', (tester) => tester.tap(find.byKey(const ValueKey('help-assistant-action-device-setup')))),
  ]) {
    testWidgets('the setup $name in an answer opens the unlock drawer of a locked Click V2', (tester) async {
      propPrefs.initialize(core.settings.prefs);
      core.actionHandler = StubActions();
      await core.settings.setClickV2OnboardingDone(true);
      await core.settings.setUnlockWithZwift(true);
      final click = ZwiftClickV2(BleDevice(deviceId: 'assistant-click', name: 'Zwift Click'))
        ..isConnected = true
        ..buttonState.value = const ZwiftButtonState(ZwiftButtonPhase.locked);
      expect(click.setupNeed, isNotNull);
      core.connection.devices.add(click);
      addTearDown(() => core.connection.devices.remove(click));

      final service = _FakeService()
        ..replies.add(
          () => const HelpAssistantReply(
            text: 'Your Click is locked.\n\n1. Tap [Unlock now](bikecontrol://app/device-setup).',
            suggestSupport: false,
          ),
        );
      await pump(tester, HelpAssistantPage(service: service));
      await ask(tester, 'Click dead');

      await tapLink(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(UnlockPage), findsOneWidget);
    });
  }

  testWidgets('the AI disclaimer sits on top until closed, then stays closed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await pump(tester, HelpAssistantPage(service: _FakeService()));
    await tester.pump();
    final banner = find.byKey(const ValueKey('help-assistant-disclaimer'));
    expect(banner, findsOneWidget);
    expect(
      tester.getTopLeft(banner).dy,
      lessThan(tester.getTopLeft(find.text(l.helpAssistantIntro)).dy),
      reason: 'above the chat, not under the composer',
    );

    await tester.tap(find.byKey(const ValueKey('help-assistant-disclaimer-close')));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);

    await pump(tester, const SizedBox());
    await pump(tester, HelpAssistantPage(service: _FakeService()));
    await tester.pump();
    expect(banner, findsNothing, reason: 'closed for good on this device');
  });

  testWidgets('thumbs up rates the answer and thanks the rider', (tester) async {
    final service = _FakeService()..replies.add(() => rated);
    await pump(tester, HelpAssistantPage(service: service));
    await ask(tester, 'No gears');

    expect(find.text(l.helpAssistantFeedbackThanks), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-assistant-rate-up-t-1')));
    await tester.pumpAndSettle();
    expect(service.ratings.single.$1, 't-1');
    expect(service.ratings.single.$2, HelpAssistantRating.up);
    expect(service.ratings.single.$3, isEmpty);
    expect(find.text(l.helpAssistantFeedbackThanks), findsOneWidget);
    expect(find.text(l.helpAssistantReasonWrong), findsNothing, reason: 'reasons only on thumbs down');
  });

  testWidgets('thumbs down asks what was off and offers support', (tester) async {
    final service = _FakeService()..replies.add(() => rated);
    await pump(tester, HelpAssistantPage(service: service));
    await ask(tester, 'No gears');
    expect(find.byKey(const ValueKey('help-assistant-contact-support')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('help-assistant-rate-down-t-1')));
    await tester.pumpAndSettle();
    expect(service.ratings.single.$2, HelpAssistantRating.down);
    expect(find.text(l.helpAssistantFeedbackReasonsTitle), findsOneWidget);
    expect(find.byKey(const ValueKey('help-assistant-contact-support')), findsOneWidget);

    final chipBefore = tester.getSize(
      find.ancestor(of: find.text(l.helpAssistantReasonWrong), matching: find.byType(Button)),
    );
    await tester.tap(find.text(l.helpAssistantReasonWrong));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.ancestor(of: find.text(l.helpAssistantReasonWrong), matching: find.byType(Button))),
      chipBefore,
      reason: 'picking a reason must not resize the chip and re-wrap the row',
    );
    await tester.tap(find.text(l.helpAssistantReasonTooLong));
    await tester.pumpAndSettle();
    expect(service.ratings.last.$2, HelpAssistantRating.down);
    expect(service.ratings.last.$3, [HelpAssistantReason.wrong, HelpAssistantReason.tooLong]);

    await tester.tap(find.text(l.helpAssistantReasonWrong));
    await tester.pumpAndSettle();
    expect(service.ratings.last.$3, [HelpAssistantReason.tooLong], reason: 'a second tap takes a reason back');
  });

  testWidgets('an answer the server did not store cannot be rated', (tester) async {
    final service = _FakeService()..replies.add(() => const HelpAssistantReply(text: 'Hi', suggestSupport: false));
    await pump(tester, HelpAssistantPage(service: service));
    await ask(tester, 'Hello');
    expect(find.byIcon(LucideIcons.thumbsUp), findsNothing);
  });

  testWidgets('contacting support is reported once', (tester) async {
    final service = _FakeService()
      ..replies.add(() => const HelpAssistantReply(text: 'Please contact support.', suggestSupport: true));
    await pump(tester, HelpAssistantPage(service: service, onContactSupport: (_, _) {}));
    await ask(tester, 'Refund?');

    await tester.tap(find.byKey(const ValueKey('help-assistant-contact-support')));
    await tester.tap(find.byKey(const ValueKey('help-assistant-contact-support')));
    expect(service.escalations, 1);
  });

  group('opened from a screen', () {
    const clickV2 = AssistantScreenContext(
      id: AssistantScreenId.deviceDetails,
      name: 'Zwift Click V2',
      details: ['Left side: waiting for unlock', 'Battery 74%'],
    );

    testWidgets('sends the screen with each question, without showing it in the chat', (tester) async {
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Unlock it.', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: service, screen: clickV2));

      expect(find.text('Zwift Click V2'), findsNothing);
      expect(find.textContaining('Left side: waiting for unlock'), findsNothing);

      await ask(tester, 'Why does it not work?');
      expect(service.screensAsked.single, clickV2);
    });

    testWidgets('opened from a screen, the welcome is short: the chip already says what it sees', (tester) async {
      await pump(tester, HelpAssistantPage(service: _FakeService(), screen: clickV2));
      expect(find.text(l.helpAssistantIntroScreen), findsOneWidget);
      expect(find.text(l.helpAssistantIntro), findsNothing);
    });

    testWidgets('without a screen the welcome is the full intro', (tester) async {
      await pump(tester, HelpAssistantPage(service: _FakeService()));
      expect(find.text(l.helpAssistantIntro), findsOneWidget);
      expect(find.text(l.helpAssistantIntroScreen), findsNothing);
    });

    testWidgets('suggests questions for that screen, and a tap sends one', (tester) async {
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Hold both buttons.', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: service, screen: clickV2));

      for (final q in [
        l.assistantSuggestDeviceDetails1,
        l.assistantSuggestDeviceDetails2,
        l.assistantSuggestDeviceDetails3,
      ]) {
        expect(find.text(q), findsOneWidget, reason: q);
      }
      expect(find.text(l.helpAssistantExample1), findsNothing, reason: 'not the generic examples');

      await tester.tap(find.text(l.assistantSuggestDeviceDetails1));
      await tester.pumpAndSettle();
      expect(service.calls.single.single.text, l.assistantSuggestDeviceDetails1);
      expect(find.text(l.assistantSuggestDeviceDetails2), findsNothing, reason: 'only before the first question');
    });

    testWidgets('a screen without its own suggestions offers the generic examples', (tester) async {
      await pump(
        tester,
        HelpAssistantPage(
          service: _FakeService(),
          screen: const AssistantScreenContext(id: AssistantScreenId.zoneMode, name: 'Zone mode'),
        ),
      );
      expect(find.text(l.helpAssistantExample1), findsOneWidget);
    });

    testWidgets('following the screens: the next question carries the new screen, the conversation stays', (tester) async {
      final registry = AssistantScreenRegistry()
        ..setTab(() => const AssistantScreenContext(id: AssistantScreenId.ride, name: 'Ride'));
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Answer one', suggestSupport: false))
        ..replies.add(() => const HelpAssistantReply(text: 'Answer two', suggestSupport: false));
      await pump(
        tester,
        HelpAssistantPage(service: service, screen: registry.snapshot(), followScreen: registry.current),
      );
      await ask(tester, 'On Ride');

      registry.setTab(
        () => const AssistantScreenContext(id: AssistantScreenId.devices, name: 'Devices', details: ['2 devices']),
      );
      await tester.pumpAndSettle();
      expect(find.text('Answer one'), findsOneWidget, reason: 'the conversation is kept');

      await ask(tester, 'On Devices');
      expect(service.screensAsked.map((s) => s?.id), [AssistantScreenId.ride, AssistantScreenId.devices]);
    });

    testWidgets('as a side panel: a close button instead of back', (tester) async {
      var closed = 0;
      await pump(tester, HelpAssistantPage(service: _FakeService(), screen: clickV2, onClose: () => closed++));
      expect(find.byKey(const ValueKey('page-header-back')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('help-assistant-panel-close')));
      expect(closed, 1);
    });
  });

  group('the conversation survives closing the assistant', () {
    testWidgets('reopened, it shows the conversation so far and goes on with it', (tester) async {
      final first = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Is the LED blinking?', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: first));
      await ask(tester, 'Click not found');

      await pump(tester, const SizedBox());
      final second = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Hold the button.', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: second));
      await tester.pumpAndSettle();

      expect(find.text('Is the LED blinking?'), findsOneWidget);
      expect(find.text(l.helpAssistantExample1), findsNothing, reason: 'no examples in a conversation');
      await ask(tester, 'Yes');
      expect(second.calls.single.map((t) => t.text), ['Click not found', 'Is the LED blinking?', 'Yes']);
      expect(second.conversationIdsAsked.single, first.conversationIdsAsked.single,
          reason: 'one conversation in the stored history');
    });

    testWidgets('an answer that arrives after closing is there when reopened', (tester) async {
      final reply = Completer<HelpAssistantReply>();
      final first = _FakeService()..replies.add(() => reply.future);
      await pump(tester, HelpAssistantPage(service: first));
      await tester.enterText(find.byKey(const ValueKey('help-assistant-field')), 'Click not found');
      await tester.tap(find.byIcon(LucideIcons.send));
      await tester.pump();

      await pump(tester, const SizedBox());
      reply.complete(const HelpAssistantReply(text: 'Late answer', suggestSupport: false));
      await tester.pump();

      await pump(tester, HelpAssistantPage(service: _FakeService()));
      await tester.pumpAndSettle();
      expect(find.text('Click not found'), findsOneWidget);
      expect(find.text('Late answer'), findsOneWidget);
    });

    testWidgets('signing out while the assistant is open changes the next conversation id', (tester) async {
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'First answer', suggestSupport: false))
        ..replies.add(() => const HelpAssistantReply(text: 'Fresh answer', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: service));
      await ask(tester, 'Before sign-out');
      HelpAssistantConversation.shared.onAuthChange(AuthChangeEvent.signedOut);
      await tester.pumpAndSettle();
      await ask(tester, 'After sign-out');
      expect(service.calls.last.map((turn) => turn.text), ['After sign-out']);
      expect(service.conversationIdsAsked.last, isNot(service.conversationIdsAsked.first));
      expect(service.conversationIdsAsked.last, HelpAssistantConversation.shared.id);
    });

    testWidgets('New chat starts over with an empty conversation', (tester) async {
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'First answer', suggestSupport: false))
        ..replies.add(() => const HelpAssistantReply(text: 'Fresh answer', suggestSupport: false));
      await pump(tester, HelpAssistantPage(service: service));
      final newChat = find.byKey(const ValueKey('help-assistant-new-chat'));
      expect(newChat, findsNothing, reason: 'nothing to start over from yet');

      await ask(tester, 'Old question');
      await tester.tap(newChat);
      await tester.pumpAndSettle();
      expect(find.text('First answer'), findsNothing);
      expect(find.text(l.helpAssistantExample1), findsOneWidget);
      expect(newChat, findsNothing);

      await ask(tester, 'New question');
      expect(service.calls.last.map((t) => t.text), ['New question']);
      expect(service.conversationIdsAsked.last, isNot(service.conversationIdsAsked.first));
    });
    testWidgets('a chat whose last message is over a week old is gone when the assistant opens', (tester) async {
      var now = DateTime(2026, 12, 1);
      final conversation = HelpAssistantConversation.load(() => core.settings.prefs, now: () => now)
        ..addTurn(const HelpAssistantTurn.rider('Old question'))
        ..addTurn(const HelpAssistantTurn.assistant('Old answer'))
        ..changed();
      now = DateTime(2026, 12, 9);
      await pump(tester, HelpAssistantPage(service: _FakeService(), conversation: conversation));
      await tester.pumpAndSettle();
      expect(find.text('Old answer'), findsNothing);
      expect(find.text(l.helpAssistantExample1), findsOneWidget);
    });

    testWidgets('a rating is kept across a restart', (tester) async {
      final service = _FakeService()
        ..replies.add(() => const HelpAssistantReply(text: 'Answer', suggestSupport: false, turnId: 't-1'));
      await pump(tester, HelpAssistantPage(service: service));
      await ask(tester, 'Question');
      await tester.tap(find.byKey(const ValueKey('help-assistant-rate-down-t-1')));
      await tester.pumpAndSettle();

      final restored = HelpAssistantConversation.load(() => core.settings.prefs);
      expect(restored.turns.map((t) => t.text), ['Question', 'Answer']);
      expect(restored.feedback[1]?.rating, HelpAssistantRating.down);
    });
  });

  test('splitLinkText finds the bracketed link, and falls back to plain text', () {
    expect(splitLinkText('Share my [app log], so'), ('Share my ', 'app log', ', so'));
    expect(splitLinkText('[App-Log] teilen'), ('', 'App-Log', ' teilen'));
    expect(splitLinkText('no link'), ('no link', '', ''));
  });
}
