// In-app feedback: a rider taps thumbs up/down, writes a note, and it lands
// in the `submit-feedback` edge function. The session may be anonymous — no
// sign-in is required to leave feedback — but the composer can offer to link
// an email afterwards so we can follow up.
import 'dart:io';

import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/auth/account_session.dart';
import 'package:bike_control/utils/auth/social_sign_in.dart' show AppleIdTokenResult, GoogleIdTokenResult;
import 'package:bike_control/utils/core.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum FeedbackSentiment { up, down }

enum FeedbackKind { suggestion, complaint }

class FeedbackSubmissionException implements Exception {
  const FeedbackSubmissionException(this.message, {this.code});

  final String message;

  /// The Supabase Auth error code behind the failure (e.g. `email_exists`),
  /// when there is one.
  final String? code;

  @override
  String toString() => 'FeedbackSubmissionException: $message${code == null ? '' : ' ($code)'}';
}

/// [FeedbackSubmissionService.beginEmailLink] was given an address that
/// already belongs to another account, so it can't be attached to this
/// session. Signing in with that address instead would switch to that
/// account and leave this session's support chat behind.
class EmailAlreadyInUseException extends FeedbackSubmissionException {
  const EmailAlreadyInUseException(this.email, {super.code})
    : super('This email address already belongs to another account');

  final String email;
}

/// Call right before any sign-in that replaces the session (Plan & Konto's
/// provider buttons, the email code): keeps an anonymous session's token so
/// the app-wide auth listener can claim its support chat for the account
/// once signed in ([FeedbackSubmissionService.claimChatIfPending]). Does
/// nothing without an anonymous session, and never throws — a sign-in must
/// not fail over this.
Future<void> prepareSupportChatClaimBeforeSignIn(SupabaseClient client) async {
  try {
    await FeedbackSubmissionService(client: client).prepareChatClaim();
  } catch (e, s) {
    await recordError(e, s, context: 'prepareSupportChatClaimBeforeSignIn');
  }
}

/// Submits rider feedback to the `submit-feedback` edge function, creating an
/// anonymous Supabase session on demand, and offers a follow-up flow that
/// links an email address to that session.
class FeedbackSubmissionService {
  FeedbackSubmissionService({SupabaseClient? client, SharedPreferences? prefs})
    : _client = client ?? core.supabase,
      _prefsOverride = prefs;

  final SharedPreferences? _prefsOverride;

  SharedPreferences get _prefs => _prefsOverride ?? core.settings.prefs;

  static const _claimFunction = 'claim-support-chat';

  /// The anonymous session's access token, kept from just before a sign-in
  /// until its chat has been claimed. In prefs, not memory: a browser
  /// sign-in can land after the chat page closed, or on a cold start.
  static const pendingChatClaimKey = 'support_pending_chat_claim';

  /// Shared by every instance, so the chat page and the app-wide auth
  /// listener reacting to the same sign-in send one claim, not two.
  static Future<bool>? _claimInFlight;

  /// Keeps the current anonymous session's access token so that, after a
  /// sign-in replaces the session, [claimChatIfPending] can move this
  /// rider's support chat to the account. Refreshes the token first when it
  /// would expire within half an hour (a browser sign-in can take a while).
  /// False, with nothing kept, when the session is not anonymous.
  Future<bool> prepareChatClaim() async {
    var session = _client.auth.currentSession;
    if (session == null || !session.user.isAnonymous) return false;
    final expiresAt = session.expiresAt;
    final soon = DateTime.now().add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000;
    if (expiresAt != null && expiresAt < soon) {
      try {
        session = (await _client.auth.refreshSession()).session ?? session;
      } catch (e, s) {
        await recordError(e, s, context: 'FeedbackSubmissionService.prepareChatClaim.refresh');
      }
    }
    await _prefs.setString(pendingChatClaimKey, session!.accessToken);
    return true;
  }

  bool get hasPendingChatClaim => _prefs.getString(pendingChatClaimKey) != null;

  /// Moves the anonymous chat kept by [prepareChatClaim] to the account the
  /// client is now signed in to (the `claim-support-chat` edge function
  /// checks the kept token is still a live anonymous session). Does nothing
  /// and returns false while no claim is pending or the session is still
  /// anonymous. True once the server moved a chat. A refused claim (expired
  /// or no longer anonymous token) is dropped; any other failure keeps it for
  /// the next sign-in event or app start. Throws [FeedbackSubmissionException]
  /// on failure.
  Future<bool> claimChatIfPending() => _claimInFlight ??= _claimChat().whenComplete(() => _claimInFlight = null);

  Future<bool> _claimChat() async {
    final token = _prefs.getString(pendingChatClaimKey);
    if (token == null || !hasAccount(_client.auth.currentUser)) return false;
    try {
      final response = await _client.functions.invoke(_claimFunction, body: {'anonymous_access_token': token});
      await _prefs.remove(pendingChatClaimKey);
      final data = response.data;
      return data is Map && data['claimed'] == true;
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.claimChatIfPending');
      if (e is FunctionException && e.status == 403) await _prefs.remove(pendingChatClaimKey);
      throw const FeedbackSubmissionException('Failed to move your support chat');
    }
  }

  static const _submitFunction = 'submit-feedback';

  /// GoTrue error codes meaning "this address belongs to another account".
  static const _emailTakenCodes = {'email_exists', 'user_already_exists'};

  final SupabaseClient _client;

  /// True when the current session is not a real account — either there is
  /// no session yet, or the signed-in user is anonymous. See [hasAccount].
  bool get isAnonymous => !hasAccount(_client.auth.currentSession?.user);

  /// Ensures a session (anonymous if none), then invokes the submit-feedback
  /// edge function. Throws [FeedbackSubmissionException] on any failure so
  /// the composer can keep the text and offer retry.
  Future<void> submit({
    required FeedbackSentiment sentiment,
    required FeedbackKind kind,
    required String body,
  }) async {
    await ensureSession();

    final payload = <String, dynamic>{
      'sentiment': sentiment.name,
      'kind': kind.name,
      'body': body,
      ...await _contextFields(),
    };

    try {
      await _client.functions.invoke(_submitFunction, body: payload);
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.submit');
      throw const FeedbackSubmissionException('Failed to submit feedback');
    }
  }

  /// Starts linking [email] to the anonymous session (updateUser → OTP mail).
  Future<void> beginEmailLink(String email) async {
    // Guarantees a session exists before the authenticated `updateUser` call
    // below — a no-op whenever one already does (the common case: the rider
    // reached this card after `_send()` already created one). Covers the
    // header "Sign In" button, which can be tapped before any message — and
    // therefore any session — exists yet. Called outside this method's own
    // try/catch: `ensureSession` already records and wraps its own failures,
    // so nesting it here would only double-record the same error under a
    // less accurate message.
    await ensureSession();
    try {
      await _client.auth.updateUser(UserAttributes(email: email));
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.beginEmailLink');
      final code = e is AuthException ? e.code : null;
      if (_emailTakenCodes.contains(code)) {
        throw EmailAlreadyInUseException(email, code: code);
      }
      throw FeedbackSubmissionException('Failed to start email verification', code: code);
    }
  }

  /// Confirms the 6-digit [token] for [email] (OtpType.emailChange).
  Future<void> confirmEmailLink({required String email, required String token}) async {
    try {
      await _client.auth.verifyOTP(type: OtpType.emailChange, email: email, token: token);
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.confirmEmailLink');
      throw const FeedbackSubmissionException('Failed to confirm the verification code');
    }
  }

  /// Signs in with [provider] the way `LoginPage` does, replacing whatever
  /// session is there. Needs no manual identity linking on the project, and
  /// an identity that already is its own account (one holding a purchase,
  /// say) signs in to that account rather than failing. A rider who already
  /// has a support chat calls [prepareChatClaim] first and
  /// [claimChatIfPending] once signed in, so the chat moves along. Pass [googleToken]/[appleToken] on the platforms with a
  /// native sheet; without one the provider's page opens in the browser and
  /// the result arrives later on [authStateChanges].
  Future<void> signInWithProvider(
    OAuthProvider provider, {
    GoogleIdTokenResult? googleToken,
    AppleIdTokenResult? appleToken,
  }) async {
    try {
      if (googleToken != null) {
        await _client.auth.signInWithIdToken(
          provider: OAuthProvider.google,
          idToken: googleToken.idToken,
          accessToken: googleToken.accessToken,
        );
      } else if (appleToken != null) {
        await _client.auth.signInWithIdToken(
          provider: OAuthProvider.apple,
          idToken: appleToken.idToken,
          nonce: appleToken.rawNonce,
        );
      } else {
        await _client.auth.signInWithOAuth(
          provider,
          redirectTo: kIsWeb ? null : 'bikecontrol://login/',
          authScreenLaunchMode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
        );
      }
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.signInWithProvider.${provider.name}');
      throw FeedbackSubmissionException('Failed to sign in with your ${provider.name} account');
    }
  }

  /// The session's own auth-state stream. [SupportAccountLinkCard] listens
  /// on this for the moment a browser sign-in actually completes and the
  /// session stops being anonymous — the id-token sign-ins don't need it
  /// since they already know synchronously.
  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  /// Ensures the client has a session, signing in anonymously if it has
  /// none. Public so other callers that need "a session, any session"
  /// before their own request — e.g. [SupportChatPage] sending a message
  /// with no rider signed in yet — can reuse this instead of duplicating
  /// the signInAnonymously + error-wrapping dance.
  Future<void> ensureSession() async {
    if (_client.auth.currentSession != null) return;
    try {
      await _client.auth.signInAnonymously();
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.ensureSession');
      throw const FeedbackSubmissionException('Failed to start a session');
    }
  }

  Future<Map<String, dynamic>> _contextFields() async {
    final fields = <String, dynamic>{'platform': _platform()};

    try {
      fields['locale'] = Intl.getCurrentLocale();
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.submit.locale');
    }

    try {
      final info = await PackageInfo.fromPlatform();
      fields['app_version'] = info.version;
    } catch (e, s) {
      await recordError(e, s, context: 'FeedbackSubmissionService.submit.packageInfo');
    }

    return fields;
  }

  String _platform() {
    if (kIsWeb) return 'web';
    return Platform.operatingSystem;
  }
}
