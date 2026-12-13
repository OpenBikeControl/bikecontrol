// Email sign-in: the rider types an address, Supabase mails a six-digit code,
// the rider types the code back. No deep link is involved — that is the whole
// point of the code-only flow, because `bikecontrol://` round-trips are
// unreliable on Windows/Linux and mail scanners burn one-shot links.
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/subscriptions/email_login_form.dart';
import 'package:bike_control/services/email_otp_auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'widget_snapshot.dart';

/// Stands in for Supabase's auth endpoints: records what the form asked for and
/// replays whatever the test told it to answer.
class _FakeEmailOtpAuth implements EmailOtpAuth {
  final List<String> sentTo = <String>[];
  final List<({String email, String code})> verified = <({String email, String code})>[];

  final List<({String email, String password})> passwordSignIns = <({String email, String password})>[];

  Object? sendError;
  Object? verifyError;
  Object? passwordError;

  @override
  Future<void> sendCode(String email) async {
    sentTo.add(email);
    if (sendError != null) throw sendError!;
  }

  @override
  Future<void> verifyCode({required String email, required String code}) async {
    verified.add((email: email, code: code));
    if (verifyError != null) throw verifyError!;
  }

  @override
  Future<void> signInWithPassword({required String email, required String password}) async {
    passwordSignIns.add((email: email, password: password));
    if (passwordError != null) throw passwordError!;
  }
}

Future<void> main() async {
  await ensureSnapshotHarness();

  late _FakeEmailOtpAuth auth;
  late int signedIn;

  setUp(() {
    auth = _FakeEmailOtpAuth();
    signedIn = 0;
  });

  /// The form's own clock. The binding these tests run under pumps in real
  /// time, so a wall-clock cooldown raced the machine: a busy full-suite run
  /// could sit out the whole wait before the first resend tap. The tests move
  /// this clock by hand instead.
  late DateTime now;
  setUp(() => now = DateTime(2026, 10, 5, 9));
  const cooldown = EmailLoginForm.resendCooldown;

  Future<void> pumpForm(WidgetTester tester) async {
    await tester.pumpWidget(
      ShadcnApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        theme: ThemeData(colorScheme: ColorSchemes.lightSlate, radius: 0.7),
        home: Scaffold(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: EmailLoginForm(
              auth: auth,
              cooldown: cooldown,
              clock: () => now,
              onSignedIn: () => signedIn++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> submitEmail(WidgetTester tester, String email) async {
    await tester.enterText(find.byKey(EmailLoginForm.emailFieldKey), email);
    await tester.tap(find.byKey(EmailLoginForm.sendButtonKey));
    await tester.pumpAndSettle();
  }

  /// Types [code] digit by digit into the OTP boxes, which are ordinary
  /// text fields that hand focus on to the next box as each one fills.
  Future<void> enterCode(WidgetTester tester, String code) async {
    final boxes = find.descendant(
      of: find.byKey(EmailLoginForm.codeFieldKey),
      matching: find.byType(TextField),
    );
    for (var i = 0; i < code.length; i++) {
      await tester.enterText(boxes.at(i), code[i]);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('sending a code asks Supabase to mail it and moves to code entry', (tester) async {
    await pumpForm(tester);

    await submitEmail(tester, 'rider@example.com');

    expect(auth.sentTo, <String>['rider@example.com']);
    expect(find.byKey(EmailLoginForm.codeFieldKey), findsOneWidget);
    expect(find.byKey(EmailLoginForm.emailFieldKey), findsNothing);
  });

  testWidgets('an address that is not an email never reaches Supabase', (tester) async {
    await pumpForm(tester);

    await submitEmail(tester, 'rider@');

    expect(auth.sentTo, isEmpty);
    expect(find.byKey(EmailLoginForm.errorKey), findsOneWidget);
    expect(find.byKey(EmailLoginForm.codeFieldKey), findsNothing);
  });

  testWidgets('a whitespace-padded address is trimmed before it is sent', (tester) async {
    await pumpForm(tester);

    await submitEmail(tester, '  Rider@Example.com  ');

    expect(auth.sentTo, <String>['Rider@Example.com']);
  });

  testWidgets('the right code signs the rider in', (tester) async {
    await pumpForm(tester);
    await submitEmail(tester, 'rider@example.com');

    await enterCode(tester, '123456');

    expect(auth.verified, <({String email, String code})>[(email: 'rider@example.com', code: '123456')]);
    expect(signedIn, 1);
  });

  testWidgets('a rejected code keeps the rider on the code screen with an error', (tester) async {
    await pumpForm(tester);
    await submitEmail(tester, 'rider@example.com');
    auth.verifyError = const AuthException('Token has expired or is invalid');

    await enterCode(tester, '000000');

    expect(signedIn, 0);
    expect(find.byKey(EmailLoginForm.codeFieldKey), findsOneWidget);
    expect(find.byKey(EmailLoginForm.errorKey), findsOneWidget);
  });

  testWidgets('a rate-limited send explains the wait instead of the raw error', (tester) async {
    await pumpForm(tester);
    auth.sendError = AuthApiException('over_email_send_rate_limit', statusCode: '429');

    await submitEmail(tester, 'rider@example.com');

    expect(find.byKey(EmailLoginForm.codeFieldKey), findsNothing);
    expect(
      find.text(AppLocalizations.current.tooManyCodeRequestsPleaseWait),
      findsOneWidget,
    );
  });

  testWidgets('the rider can go back and use a different address', (tester) async {
    await pumpForm(tester);
    await submitEmail(tester, 'typo@example.com');

    await tester.tap(find.byKey(EmailLoginForm.changeEmailKey));
    await tester.pumpAndSettle();

    expect(find.byKey(EmailLoginForm.emailFieldKey), findsOneWidget);
    expect(find.byKey(EmailLoginForm.codeFieldKey), findsNothing);
  });

  testWidgets('resending is blocked until the cooldown runs out', (tester) async {
    await pumpForm(tester);
    await submitEmail(tester, 'rider@example.com');

    await tester.tap(find.byKey(EmailLoginForm.resendButtonKey));
    await tester.pumpAndSettle();
    expect(auth.sentTo, hasLength(1), reason: 'still inside the cooldown');

    now = now.add(cooldown - const Duration(seconds: 1));
    await tester.tap(find.byKey(EmailLoginForm.resendButtonKey));
    await tester.pumpAndSettle();
    expect(auth.sentTo, hasLength(1), reason: 'a second before the cooldown ends');

    now = now.add(const Duration(seconds: 1));
    await tester.pump();
    await tester.tap(find.byKey(EmailLoginForm.resendButtonKey));
    await tester.pumpAndSettle();

    expect(auth.sentTo, hasLength(2));
  });

  testWidgets('code sent: the resend countdown and "use a different address" sit centred under the code', (
    tester,
  ) async {
    await pumpForm(tester);
    await submitEmail(tester, 'rider@example.com');

    final centre = tester.getCenter(find.byType(EmailLoginForm)).dx;
    // The label itself, not just a button stretched across the form.
    for (final key in [EmailLoginForm.resendButtonKey, EmailLoginForm.changeEmailKey]) {
      final label = find.descendant(of: find.byKey(key), matching: find.byType(RichText)).first;
      expect(tester.getCenter(label).dx, moreOrLessEquals(centre, epsilon: 1));
    }
  });

  // The iPad's number pad is a popover: dismissed, it stays away while the box
  // keeps the focus, and the code can't be typed.
  group('code keyboard', () {
    Future<Set<TextInputType>> codeKeyboards(WidgetTester tester, TargetPlatform platform, Size screen) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.display.size = screen;
      tester.view.display.devicePixelRatio = 1;
      addTearDown(tester.view.display.reset);
      try {
        await pumpForm(tester);
        await submitEmail(tester, 'rider@example.com');
        return tester
            .widgetList<EditableText>(
              find.descendant(of: find.byKey(EmailLoginForm.codeFieldKey), matching: find.byType(EditableText)),
            )
            .map((field) => field.keyboardType)
            .toSet();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    testWidgets('an iPad gets the full keyboard on its digits side', (tester) async {
      expect(await codeKeyboards(tester, TargetPlatform.iOS, const Size(810, 1080)), {
        const TextInputType.numberWithOptions(signed: true),
      });
    });

    testWidgets('an iPhone keeps the number pad', (tester) async {
      expect(await codeKeyboards(tester, TargetPlatform.iOS, const Size(932, 430)), {TextInputType.number});
    });

    testWidgets('an Android tablet keeps the number pad', (tester) async {
      expect(await codeKeyboards(tester, TargetPlatform.android, const Size(810, 1080)), {TextInputType.number});
    });
  });

  group('App Review account', () {
    Future<void> typeEmail(WidgetTester tester, String email) async {
      await tester.enterText(find.byKey(EmailLoginForm.emailFieldKey), email);
      await tester.pumpAndSettle();
    }

    Future<void> submitPassword(WidgetTester tester, String password) async {
      await tester.enterText(find.byKey(EmailLoginForm.passwordFieldKey), password);
      await tester.tap(find.byKey(EmailLoginForm.passwordSignInButtonKey));
      await tester.pumpAndSettle();
    }

    testWidgets('typing the address shows the password field right away, no code is mailed', (tester) async {
      await pumpForm(tester);

      await typeEmail(tester, ' BikeControlAppReview@gmail.com ');

      expect(find.byKey(EmailLoginForm.emailFieldKey), findsOneWidget);
      expect(find.byKey(EmailLoginForm.passwordFieldKey), findsOneWidget);
      expect(find.byKey(EmailLoginForm.sendButtonKey), findsNothing);
      expect(auth.sentTo, isEmpty);
    });

    testWidgets('any other address shows no password field', (tester) async {
      await pumpForm(tester);

      await typeEmail(tester, 'rider@example.com');

      expect(find.byKey(EmailLoginForm.passwordFieldKey), findsNothing);
      expect(find.byKey(EmailLoginForm.sendButtonKey), findsOneWidget);
    });

    testWidgets('the password signs the reviewer in', (tester) async {
      await pumpForm(tester);
      await typeEmail(tester, EmailLoginForm.appReviewEmail);

      await submitPassword(tester, 'hunter2');

      expect(auth.passwordSignIns, <({String email, String password})>[
        (email: EmailLoginForm.appReviewEmail, password: 'hunter2'),
      ]);
      expect(signedIn, 1);
    });

    testWidgets('a wrong password keeps the reviewer on the form with an error', (tester) async {
      await pumpForm(tester);
      await typeEmail(tester, EmailLoginForm.appReviewEmail);
      auth.passwordError = const AuthException('Invalid login credentials');

      await submitPassword(tester, 'nope');

      expect(signedIn, 0);
      expect(find.byKey(EmailLoginForm.passwordFieldKey), findsOneWidget);
      expect(find.byKey(EmailLoginForm.errorKey), findsOneWidget);
    });

    testWidgets('editing the address away hides the password field again', (tester) async {
      await pumpForm(tester);
      await typeEmail(tester, EmailLoginForm.appReviewEmail);

      await typeEmail(tester, 'rider@example.com');

      expect(find.byKey(EmailLoginForm.passwordFieldKey), findsNothing);
      expect(find.byKey(EmailLoginForm.sendButtonKey), findsOneWidget);
    });
  });
}
