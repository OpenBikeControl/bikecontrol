import 'dart:async';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/utils/auth/social_sign_in.dart';
import 'package:bike_control/utils/code_keyboard.dart';
import 'package:bike_control/utils/support/account_link_input.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sign_in_button/sign_in_button.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, AuthState, OAuthProvider;

/// Inline "Get the reply" card offering to attach an account to the rider's
/// anonymous support-chat session — email (→ 6-digit code, the same
/// two-phase flow as `FeedbackThanksStep`) or Google/Apple/GitHub/Facebook,
/// the same four providers `LoginPage` offers with no platform gating at
/// all — reusing [FeedbackSubmissionService] for the actual Supabase calls.
///
/// The providers *sign in* exactly like `LoginPage` (native id-token sheet
/// where one exists — Google on Android/iOS, Apple on iOS/macOS — and the
/// browser everywhere else, see `social_sign_in.dart`). That switches the
/// client to the account for that identity, whether it is new or already
/// existed, so a rider who already wrote in the chat would leave the chat
/// behind under the anonymous session. When there is a chat
/// ([SupportAccountLinkCard.hasChat]), the card therefore keeps the anonymous
/// session's token first ([FeedbackSubmissionService.prepareChatClaim]) and
/// claims the chat for the account once signed in
/// ([FeedbackSubmissionService.claimChatIfPending], the `claim-support-chat`
/// edge function). An id-token sign-in finishes inside the tap; a browser
/// sign-in lands later through the app's deep-link handling, which this card
/// sees on [FeedbackSubmissionService.authStateChanges]
/// ([_onAuthStateChange]). The app-wide auth listener in `main.dart` also
/// claims, for a browser sign-in that lands after this card is gone.
///
/// Identity *linking* (keeping the anonymous user id) is not used: it needs
/// manual linking on the project, and it cannot attach an identity that
/// already is its own account (chat 54a00d6b).
///
/// [SupportChatPage] has two entry points that reveal this widget — the
/// post-send prompt and the header's "Sign In" button — and both converge on
/// this one instance, so there is exactly one state machine regardless of
/// which one the rider used.
class SupportAccountLinkCard extends StatefulWidget {
  final FeedbackSubmissionService accountService;

  /// Called once, right after a sign-in (and its chat claim) or email verify
  /// succeeds, so the parent can reload the chat — after a claim it may be
  /// a different chat row — and refresh the header.
  final VoidCallback? onLinked;

  /// Puts the card away. Without it the card could not be closed at all, and
  /// on a short desktop window it was the thing standing between the rider
  /// and their own messages. No button when null.
  final VoidCallback? onDismiss;

  /// Posts text that [acceptFromChat] routed into this card to the chat after
  /// all — the rider meant it for support (e.g. "which email did you buy
  /// with?"). Resolves to whether the message went out. No button when null.
  final Future<bool> Function(String text)? onSendToChat;

  /// Whether this session already has a support chat (read at tap time).
  /// With one, a provider sign-in claims that chat for the account it lands
  /// on; without one there is nothing to move. Null counts as having a chat.
  final bool Function()? hasChat;

  /// Test seam: replaces the real Google-SDK token fetch — see
  /// support_account_link_card_test.dart.
  final Future<GoogleIdTokenResult> Function()? googleIdTokenFetcher;

  /// Test seam: replaces the real Sign in with Apple token fetch.
  final Future<AppleIdTokenResult> Function()? appleIdTokenFetcher;

  const SupportAccountLinkCard({
    super.key,
    required this.accountService,
    this.onLinked,
    this.onDismiss,
    this.onSendToChat,
    this.hasChat,
    this.googleIdTokenFetcher,
    this.appleIdTokenFetcher,
  });

  @override
  State<SupportAccountLinkCard> createState() => SupportAccountLinkCardState();
}

class SupportAccountLinkCardState extends State<SupportAccountLinkCard> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();

  /// Null until [_sendLink] succeeds — then holds the address the code was
  /// sent to and the UI switches from the email field to the code field.
  String? _codeSentTo;
  bool _linked = false;
  bool _busy = false;
  bool _failed = false;

  /// Set when [_sendLink] was refused because the address already belongs to
  /// another account. Deliberately no in-card sign-in for it: support chats
  /// are owned one-per-user, so switching to that account would leave the
  /// chat this rider is writing in behind under the anonymous session.
  String? _emailTaken;

  /// Set once a browser sign-in has been opened and until it lands (and its
  /// chat is claimed) or the rider cancels it. That sign-in replaces the
  /// session when it completes, so a message sent in between could miss the
  /// chat being moved — the chat page holds messages back while this is set.
  /// Also tells an error on the auth-state stream apart from unrelated ones
  /// ([_onAuthStateError]).
  bool _signInPending = false;

  /// Guards [_onAuthStateChange] against finishing the same sign-in twice.
  bool _finishing = false;

  /// See [_signInPending].
  bool get signInPending => _signInPending && !_linked;

  /// Set when the email or code arrived through the chat composer (see
  /// [acceptFromChat]), so the card says where the rider's text went instead
  /// of it silently vanishing from the chat.
  AccountLinkInput? _routedFromChat;

  /// The composer text [_routedFromChat] came from, verbatim, so the rider
  /// can still send it to support instead ([SupportAccountLinkCard.onSendToChat]).
  String? _routedText;
  bool _sendingRoutedToChat = false;

  /// Watches for a browser sign-in (see [_signInViaBrowser]) completing
  /// asynchronously once the deep link brings the app back.
  StreamSubscription<AuthState>? _authStateSub;

  @override
  void initState() {
    super.initState();
    _authStateSub = widget.accountService.authStateChanges.listen(
      _onAuthStateChange,
      onError: _onAuthStateError,
    );
  }

  /// A browser sign-in that Supabase refused comes back as an error
  /// redirect, which supabase_flutter turns into an error on this stream
  /// rather than a session. Without this the rider returns from the browser
  /// to a card that never changes. Errors with no browser sign-in under way
  /// (e.g. a failed token refresh) are only recorded.
  Future<void> _onAuthStateError(Object e, StackTrace s) async {
    await recordError(e, s, context: 'Support account link: auth state');
    if (!mounted || _linked || !_signInPending || e is! AuthException) return;
    setState(() {
      _signInPending = false;
      _busy = false;
      _failed = true;
    });
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  /// Fires on every auth-state change. Only finishes a browser sign-in that
  /// is pending here — the id-token sign-ins and the email verify finish
  /// inside their own calls — by claiming the chat, then flipping `_linked`.
  Future<void> _onAuthStateChange(AuthState state) async {
    if (_linked || _finishing || !mounted || !_signInPending) return;
    if (widget.accountService.isAnonymous) return;
    _finishing = true;
    try {
      await widget.accountService.claimChatIfPending();
      if (!mounted) return;
      setState(() {
        _linked = true;
        _busy = false;
        _signInPending = false;
      });
      widget.onLinked?.call();
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.claimAfterBrowserSignIn');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _signInPending = false;
        _failed = true;
      });
    } finally {
      _finishing = false;
    }
  }

  /// Whether the card is waiting for the 6-digit code the rider requested.
  bool get awaitingCode => !_linked && _codeSentTo != null;

  /// Takes an email address or code the rider typed into the chat composer
  /// instead of into this card, and runs the step it belongs to.
  ///
  /// Only claims input while the rider is actually in the link flow: an email
  /// only while the card is on screen ([cardVisible]), a code only while one
  /// was requested. Returns false — the caller posts [text] to the chat as a
  /// normal message — for anything else, including while the card is busy or
  /// already linked, so a rider's message is never dropped silently.
  bool acceptFromChat(AccountLinkInput input, {required String text, required bool cardVisible}) {
    if (_linked || _busy) return false;
    switch (input) {
      case AccountLinkEmail(:final email):
        if (!cardVisible) return false;
        _codeController.clear();
        _emailController.text = email;
        setState(() {
          _codeSentTo = null;
          _routedFromChat = input;
          _routedText = text;
        });
        _sendLink();
        return true;
      case AccountLinkCode(:final code):
        if (_codeSentTo == null) return false;
        _codeController.text = code;
        setState(() {
          _routedFromChat = input;
          _routedText = text;
        });
        _verify();
        return true;
    }
  }

  Future<void> _sendRoutedToChat() async {
    final text = _routedText;
    final onSendToChat = widget.onSendToChat;
    if (text == null || onSendToChat == null || _sendingRoutedToChat) return;
    setState(() => _sendingRoutedToChat = true);
    final sent = await onSendToChat(text);
    if (!mounted) return;
    setState(() {
      _sendingRoutedToChat = false;
      if (sent) {
        _routedFromChat = null;
        _routedText = null;
      }
    });
  }

  /// Back from the code step to the email step, e.g. after a typo in the
  /// address the code went to.
  void _changeEmail() {
    _codeController.clear();
    setState(() {
      _codeSentTo = null;
      _failed = false;
      _routedFromChat = null;
      _routedText = null;
    });
  }

  Future<void> _sendLink() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _emailTaken = null;
    });
    try {
      await widget.accountService.beginEmailLink(email);
      if (!mounted) return;
      setState(() {
        _codeSentTo = email;
        _busy = false;
      });
    } on EmailAlreadyInUseException catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.beginEmailLink.emailExists');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _emailTaken = e.email;
      });
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.beginEmailLink');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  Future<void> _verify() async {
    final email = _codeSentTo;
    final code = _codeController.text.trim();
    if (email == null || code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.accountService.confirmEmailLink(email: email, token: code);
      if (!mounted) return;
      setState(() {
        _linked = true;
        _busy = false;
      });
      widget.onLinked?.call();
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.confirmEmailLink');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  /// See [SupportAccountLinkCard.hasChat].
  bool get _hasChat => widget.hasChat?.call() ?? true;

  // Google/Apple each use the native id-token sheet where it exists on this
  // platform and the browser otherwise, exactly like LoginPage's own
  // `_nativeGoogleSignIn`/`_signInWithApple` with the same
  // `supportsNative*SignIn` checks. GitHub and Facebook have no native SDK
  // here, so always the browser.
  Future<void> _signInWithGoogle() => supportsNativeGoogleSignIn
      ? _signInNative(OAuthProvider.google, () async {
          final fetch = widget.googleIdTokenFetcher ?? fetchGoogleIdToken;
          return (googleToken: await fetch(), appleToken: null);
        })
      : _signInViaBrowser(OAuthProvider.google);

  Future<void> _signInWithApple() => supportsNativeAppleSignIn
      ? _signInNative(OAuthProvider.apple, () async {
          final fetch = widget.appleIdTokenFetcher ?? fetchAppleIdToken;
          return (googleToken: null, appleToken: await fetch());
        })
      : _signInViaBrowser(OAuthProvider.apple);

  Future<void> _signInWithGithub() => _signInViaBrowser(OAuthProvider.github);

  Future<void> _signInWithFacebook() => _signInViaBrowser(OAuthProvider.facebook);

  /// Native sheet → id-token sign-in → claim, all inside this call.
  Future<void> _signInNative(
    OAuthProvider provider,
    Future<({GoogleIdTokenResult? googleToken, AppleIdTokenResult? appleToken})> Function() fetchToken,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final tokens = await fetchToken();
      final claim = _hasChat && await widget.accountService.prepareChatClaim();
      await widget.accountService.signInWithProvider(
        provider,
        googleToken: tokens.googleToken,
        appleToken: tokens.appleToken,
      );
      if (claim) await widget.accountService.claimChatIfPending();
      if (!mounted) return;
      setState(() {
        _linked = true;
        _busy = false;
      });
      widget.onLinked?.call();
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.signIn.${provider.name}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  /// Opens the provider's sign-in page in the browser. Only resolves once
  /// the tab has opened; [_onAuthStateChange] finishes (claims) once the
  /// sign-in lands back in the app.
  Future<void> _signInViaBrowser(OAuthProvider provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      if (_hasChat) await widget.accountService.prepareChatClaim();
      await widget.accountService.signInWithProvider(provider);
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.signInViaBrowser.${provider.name}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _signInPending = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    if (_linked) {
      return _capped(
        Container(
          key: const ValueKey('support-account-linked'),
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: BkStatusColors.of(context).successWash,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BkStatusColors.of(context).success),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.check, size: 16, color: BkStatusColors.of(context).success),
              const Gap(9),
              Expanded(
                child: Text(
                  l10n.supportAccountLinkedNote,
                  style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              ?_dismissButton(context),
            ],
          ),
        ),
      );
    }

    // Only offered ahead of the email step — once the rider has an email
    // code in flight, let that finish rather than also surfacing the social
    // buttons. Unlike before, this no longer depends on native SDK support:
    // all four render everywhere, matching LoginPage exactly — each button
    // just picks the id-token sheet or the browser internally (see
    // _signInWithGoogle/_signInWithApple above).
    final showSocialButtons = _codeSentTo == null;

    return _capped(
      Container(
        key: const ValueKey('support-account-link-card'),
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: cs.muted.withAlpha(120),
          borderRadius: BorderRadius.circular(12),
          // The code step is where riders went wrong most — they typed the
          // code into the chat below. Make this card the obvious place.
          border: _codeSentTo != null ? Border.all(color: cs.primary, width: 1.5) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.supportAccountLinkTitle,
                    style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                ?_dismissButton(context),
              ],
            ),
            const Gap(3),
            if (_codeSentTo case final sentTo?)
              Text(
                l10n.supportAccountCodeSentBody(sentTo),
                key: const ValueKey('support-account-code-sent'),
                style: context.typography.xSmall.copyWith(color: cs.foreground),
              )
            else
              Text(l10n.supportAccountLinkBody, style: context.typography.xSmall.copyWith(color: cs.mutedForeground)),
            const Gap(11),
            if (showSocialButtons) ...[
              SignInButton(Buttons.google, onPressed: _signInWithGoogle),
              const Gap(8),
              SignInButton(Buttons.apple, onPressed: _signInWithApple),
              const Gap(8),
              SignInButton(Buttons.gitHub, onPressed: _signInWithGithub),
              const Gap(8),
              SignInButton(Buttons.facebook, onPressed: _signInWithFacebook),
              const Gap(11),
              Divider(child: Text(l10n.orSeparator).small.muted),
              const Gap(11),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _codeSentTo == null
                      ? TextField(
                          key: const ValueKey('support-account-email-field'),
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          placeholder: Text(l10n.emailAddress),
                          onSubmitted: (_) => _sendLink(),
                        )
                      : TextField(
                          key: const ValueKey('support-account-code-field'),
                          controller: _codeController,
                          keyboardType: codeKeyboardType(context),
                          autofocus: true,
                          placeholder: Text(l10n.feedbackEmailCodeHint),
                          onSubmitted: (_) => _verify(),
                        ),
                ),
                const Gap(8),
                PrimaryButton(
                  key: ValueKey(_codeSentTo == null ? 'support-account-email-send' : 'support-account-code-verify'),
                  onPressed: _busy ? null : (_codeSentTo == null ? _sendLink : _verify),
                  child: _busy
                      ? const SmallProgressIndicator()
                      : Text(_codeSentTo == null ? l10n.supportAccountLinkAddButton : l10n.feedbackEmailVerifyButton),
                ),
              ],
            ),
            if (_routedFromChat != null) ...[
              const Gap(8),
              Text(
                _routedFromChat is AccountLinkEmail ? l10n.supportAccountRoutedEmail : l10n.supportAccountRoutedCode,
                key: const ValueKey('support-account-routed-note'),
                style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
              ),
              if (widget.onSendToChat != null && _routedText != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Button.ghost(
                    key: const ValueKey('support-account-routed-send-to-chat'),
                    style: const ButtonStyle.ghost(size: ButtonSize.small),
                    onPressed: _sendingRoutedToChat ? null : _sendRoutedToChat,
                    child: Text(l10n.supportAccountRoutedSendToChat),
                  ),
                ),
            ],
            if (_codeSentTo != null) ...[
              const Gap(4),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Button.ghost(
                  key: const ValueKey('support-account-change-email'),
                  style: const ButtonStyle.ghost(size: ButtonSize.small),
                  onPressed: _busy ? null : _changeEmail,
                  child: Text(l10n.supportAccountChangeEmail),
                ),
              ),
            ],
            if (signInPending) ...[
              const Gap(8),
              Text(
                l10n.supportSignInPendingHint,
                key: const ValueKey('support-account-sign-in-pending'),
                style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Button.ghost(
                  key: const ValueKey('support-account-sign-in-cancel'),
                  style: const ButtonStyle.ghost(size: ButtonSize.small),
                  onPressed: () => setState(() => _signInPending = false),
                  child: Text(l10n.cancel),
                ),
              ),
            ],
            if (_emailTaken case final taken?) ...[
              const Gap(8),
              Text(
                l10n.supportAccountLinkEmailTaken(taken),
                key: const ValueKey('support-account-email-taken'),
                style: context.typography.xSmall.copyWith(color: cs.destructive),
              ),
            ],
            if (_failed) ...[
              const Gap(8),
              Text(
                l10n.supportAccountLinkFailed,
                style: context.typography.xSmall.copyWith(color: cs.destructive),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget? _dismissButton(BuildContext context) {
    final onDismiss = widget.onDismiss;
    if (onDismiss == null) return null;
    return BkIconButton.ghost(
      key: const ValueKey('support-account-link-dismiss'),
      icon: const Icon(LucideIcons.x, size: 16),
      label: AppLocalizations.of(context).a11yDismiss,
      size: ButtonSize.small,
      onPressed: onDismiss,
    );
  }

  /// Caps content width and centers it on desktop — this card used to
  /// stretch to the full window width there. Same idiom and the same
  /// maxWidth as `ClickV2OnboardingPage`'s own fix (Center + ConstrainedBox)
  /// rather than a new number — but with `heightFactor: 1`, matching
  /// help_answer_sheet.dart's version of the same idiom rather than the
  /// full-page one: this card is one sibling inside SupportChatPage's own
  /// Column, not a page's whole content, so a plain `Center` (no factor)
  /// would greedily fill all remaining vertical space in that Column
  /// instead of just wrapping its own natural height, pushing the composer
  /// below it out of place.
  Widget _capped(Widget child) {
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: child,
      ),
    );
  }
}
