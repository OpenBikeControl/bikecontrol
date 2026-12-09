import 'dart:async';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/feedback_submission_service.dart';
import 'package:bike_control/utils/auth/social_sign_in.dart';
import 'package:bike_control/utils/support/account_link_input.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:sign_in_button/sign_in_button.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, AuthState, OAuthProvider;

/// Inline "Get the reply" card offering to link an account to the rider's
/// anonymous support-chat session — email (→ 6-digit code, the same
/// two-phase flow as `FeedbackThanksStep`) or Google/Apple/GitHub/Facebook,
/// the same four providers `LoginPage` offers with no platform gating at
/// all — reusing [FeedbackSubmissionService] for the actual Supabase calls
/// since the account-linking logic isn't feedback-specific.
///
/// Every provider deliberately *links* the identity onto the current
/// session rather than signing in the way `LoginPage` does with the same
/// provider. The chat's session is anonymous and already owns rows (the
/// messages this rider just sent) — a plain sign-in would find-or-create a
/// *different* user for that identity and switch the client to it,
/// orphaning the anonymous chat. Linking keeps the session's user id (and
/// therefore the chat) exactly as it was, just with a permanent identity
/// attached — confirmed by support_account_link_card_test.dart, which
/// asserts the session's user id is unchanged after a simulated link on
/// every path below.
///
/// Two different link mechanisms back that, matching `LoginPage`'s own
/// native-vs-browser-redirect split (see `social_sign_in.dart`) provider by
/// provider and platform by platform:
///  - Where a native id-token SDK exists — Google on Android/iOS, Apple on
///    iOS/macOS — [FeedbackSubmissionService.linkGoogleIdentity]/
///    [FeedbackSubmissionService.linkAppleIdentity] call GoTrue's
///    `linkIdentityWithIdToken` directly, so linking completes
///    synchronously within the same call ([_linkWithGoogleNative]/
///    [_linkWithAppleNative]).
///  - Everywhere else — GitHub and Facebook always (no native SDK for
///    either on any platform here), plus Google/Apple wherever the native
///    path above doesn't apply — [FeedbackSubmissionService.linkOAuthIdentity]
///    drives GoTrue's browser-redirect `linkIdentity` instead: the same
///    mechanism `LoginPage.signInWithOAuth` uses for these providers,
///    except tied to the current session rather than signing in fresh. That
///    call only resolves once the browser tab opens — actual completion
///    arrives later through the app's existing deep-link handling, so
///    [_linkViaOAuthRedirect] doesn't flip `_linked` itself; this widget
///    instead listens on [FeedbackSubmissionService.authStateChanges] for
///    the moment the session stops being anonymous (see
///    [_onAuthStateChange]), exactly how `LoginPage` leaves its own
///    `signInWithOAuth` calls for these providers to the app's normal
///    reactive auth-state handling instead of awaiting completion inline.
///
/// [SupportChatPage] has two entry points that reveal this widget — the
/// post-send prompt and the header's "Sign In" button — and both converge on
/// this one instance, so there is exactly one state machine regardless of
/// which one the rider used.
class SupportAccountLinkCard extends StatefulWidget {
  final FeedbackSubmissionService accountService;

  /// Called once, right after a link/verify succeeds, so the parent can
  /// refresh anything that reads [FeedbackSubmissionService.isAnonymous]
  /// itself (the chat header).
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
  /// Without one there is nothing to orphan, so every provider signs in the
  /// way `LoginPage` does instead of linking onto the session: that needs no
  /// manual identity linking on the project, and an identity that is already
  /// its own account (the one holding a purchase, say) lands the rider on
  /// that account instead of failing. Null counts as having a chat.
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

  /// Set alongside [_failed] when the identity already belongs to another
  /// account, so the card can tell the rider to sign in with it instead.
  bool _alreadyLinked = false;

  /// Set once a link was refused because the project has manual identity
  /// linking switched off. No provider can link then, and signing in instead
  /// would orphan the chat, so the card drops the provider buttons and points
  /// to the email link, which still works.
  bool _socialUnavailable = false;

  /// Set when [_sendLink] was refused because the address already belongs to
  /// another account. Deliberately no in-card sign-in for it: support chats
  /// are owned one-per-user, so switching to that account would leave the
  /// chat this rider is writing in behind under the anonymous session.
  String? _emailTaken;

  /// Set once a browser sign-in (not a link) has been opened and until it
  /// lands or the rider cancels it. That sign-in replaces the session when it
  /// completes, so a chat started in between would be left behind under the
  /// anonymous one — the chat page holds messages back while this is set.
  bool _signInPending = false;

  /// Set while a browser link or sign-in has opened and its redirect has not
  /// come back yet, so an error on the auth-state stream can be told apart
  /// from unrelated ones. See [_onAuthStateError].
  bool _redirectPending = false;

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

  /// Watches for a browser-redirect link (see [_linkViaOAuthRedirect])
  /// completing asynchronously once the deep link brings the app back.
  StreamSubscription<AuthState>? _authStateSub;

  @override
  void initState() {
    super.initState();
    _authStateSub = widget.accountService.authStateChanges.listen(
      _onAuthStateChange,
      onError: _onAuthStateError,
    );
  }

  /// A browser link or sign-in that Supabase refused comes back as an error
  /// redirect, which supabase_flutter turns into an error on this stream
  /// rather than a session. Without this the rider returns from the browser
  /// to a card that never changes. Errors with no browser flow under way
  /// (e.g. a failed token refresh) are only recorded.
  Future<void> _onAuthStateError(Object e, StackTrace s) async {
    await recordError(e, s, context: 'Support account link: auth state');
    if (!mounted || _linked || !_redirectPending || e is! AuthException) return;
    setState(() {
      _redirectPending = false;
      _signInPending = false;
      _busy = false;
      _failed = true;
      _alreadyLinked = isIdentityAlreadyLinkedError(e);
    });
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  /// Fires on every auth-state change, including the id-token links below
  /// (which already flip `_linked` synchronously themselves) — guarded so
  /// this only ever *adds* the redirect-completion case rather than acting
  /// twice for the same link.
  void _onAuthStateChange(AuthState state) {
    if (_linked || !mounted) return;
    if (!widget.accountService.isAnonymous) {
      setState(() {
        _linked = true;
        _busy = false;
        _signInPending = false;
        _redirectPending = false;
      });
      widget.onLinked?.call();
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
      _alreadyLinked = false;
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
      _alreadyLinked = false;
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
  bool get _signInInstead => !(widget.hasChat?.call() ?? true);

  // Dispatchers: Google/Apple each pick the native id-token path where it
  // exists on this platform, falling back to the browser-redirect link
  // exactly like LoginPage's own `_nativeGoogleSignIn`/`_signInWithApple`
  // do with the same `supportsNative*SignIn` checks.
  Future<void> _linkWithGoogle() =>
      supportsNativeGoogleSignIn ? _linkWithGoogleNative() : _linkViaOAuthRedirect(OAuthProvider.google);

  Future<void> _linkWithApple() =>
      supportsNativeAppleSignIn ? _linkWithAppleNative() : _linkViaOAuthRedirect(OAuthProvider.apple);

  // Neither has a native SDK integration on any platform here — matching
  // LoginPage's own `_signInWithGithub`/`_signInWithFacebook`, always the
  // browser-redirect link.
  Future<void> _linkWithGithub() => _linkViaOAuthRedirect(OAuthProvider.github);

  Future<void> _linkWithFacebook() => _linkViaOAuthRedirect(OAuthProvider.facebook);

  Future<void> _linkWithGoogleNative() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _alreadyLinked = false;
    });
    try {
      final fetch = widget.googleIdTokenFetcher ?? fetchGoogleIdToken;
      final token = await fetch();
      if (_signInInstead) {
        await widget.accountService.signInWithProvider(OAuthProvider.google, googleToken: token);
      } else {
        await widget.accountService.linkGoogleIdentity(idToken: token.idToken, accessToken: token.accessToken);
      }
      if (!mounted) return;
      setState(() {
        _linked = true;
        _busy = false;
      });
      widget.onLinked?.call();
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.linkGoogleIdentity');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _socialUnavailable = e is SocialLinkingUnavailableException;
        _failed = !_socialUnavailable;
        _alreadyLinked = e is IdentityAlreadyLinkedException;
      });
    }
  }

  Future<void> _linkWithAppleNative() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _alreadyLinked = false;
    });
    try {
      final fetch = widget.appleIdTokenFetcher ?? fetchAppleIdToken;
      final token = await fetch();
      if (_signInInstead) {
        await widget.accountService.signInWithProvider(OAuthProvider.apple, appleToken: token);
      } else {
        await widget.accountService.linkAppleIdentity(idToken: token.idToken, nonce: token.rawNonce);
      }
      if (!mounted) return;
      setState(() {
        _linked = true;
        _busy = false;
      });
      widget.onLinked?.call();
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.linkAppleIdentity');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _socialUnavailable = e is SocialLinkingUnavailableException;
        _failed = !_socialUnavailable;
        _alreadyLinked = e is IdentityAlreadyLinkedException;
      });
    }
  }

  /// The browser-redirect path for every provider without a native
  /// id-token SDK on this platform — see this file's header. Only resolves
  /// once the OAuth tab has opened, not once the rider has actually
  /// approved it there, so — unlike the two native methods above —
  /// `_linked` isn't set here; [_onAuthStateChange] flips it once the
  /// session stops being anonymous.
  Future<void> _linkViaOAuthRedirect(OAuthProvider provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _alreadyLinked = false;
    });
    final signIn = _signInInstead;
    try {
      if (signIn) {
        await widget.accountService.signInWithProvider(provider);
      } else {
        await widget.accountService.linkOAuthIdentity(provider);
      }
    } catch (e, s) {
      await recordError(e, s, context: 'SupportAccountLinkCard.linkViaOAuthRedirect.${provider.name}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _socialUnavailable = e is SocialLinkingUnavailableException;
        _failed = !_socialUnavailable;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _signInPending = signIn;
      _redirectPending = true;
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
    // just picks the id-token or the browser-redirect link internally (see
    // _linkWithGoogle/_linkWithApple above).
    final showSocialButtons = _codeSentTo == null && !_socialUnavailable;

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
              SignInButton(Buttons.google, onPressed: _linkWithGoogle),
              const Gap(8),
              SignInButton(Buttons.apple, onPressed: _linkWithApple),
              const Gap(8),
              SignInButton(Buttons.gitHub, onPressed: _linkWithGithub),
              const Gap(8),
              SignInButton(Buttons.facebook, onPressed: _linkWithFacebook),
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
                          keyboardType: TextInputType.number,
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
            if (_socialUnavailable && _codeSentTo == null) ...[
              const Gap(8),
              Text(
                l10n.supportAccountSocialLinkUnavailable,
                key: const ValueKey('support-account-social-unavailable'),
                style: context.typography.xSmall.copyWith(color: cs.foreground),
              ),
            ],
            if (_failed) ...[
              const Gap(8),
              Text(
                _alreadyLinked ? l10n.supportAccountAlreadyLinked : l10n.supportAccountLinkFailed,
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
