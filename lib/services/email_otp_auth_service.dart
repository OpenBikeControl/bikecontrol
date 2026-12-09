import 'package:bike_control/services/feedback_submission_service.dart' show prepareSupportChatClaimBeforeSignIn;
import 'package:bike_control/utils/core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Email sign-in with a one-time code: Supabase mails a six-digit code, the
/// rider types it back. Kept behind an interface so the sign-in form can be
/// tested without a live Supabase, mirroring [SupportChatService]'s injection.
abstract class EmailOtpAuth {
  /// Mails a fresh sign-in code to [email], creating the account on first use.
  Future<void> sendCode(String email);

  /// Redeems [code] for a session. Throws [AuthException] when it is wrong,
  /// expired, or already used.
  Future<void> verifyCode({required String email, required String code});

  /// Password sign-in, only offered for the App Review account: reviewers
  /// can't read a code mailed to our inbox. Throws [AuthException] when the
  /// password is wrong.
  Future<void> signInWithPassword({required String email, required String password});
}

class SupabaseEmailOtpAuth implements EmailOtpAuth {
  SupabaseEmailOtpAuth({SupabaseClient? supabase}) : _supabase = supabase ?? core.supabase;

  final SupabaseClient _supabase;

  @override
  Future<void> sendCode(String email) => _supabase.auth.signInWithOtp(email: email);

  // Both sign-ins below replace the session; an anonymous one may own a
  // support chat, kept for claiming first (see
  // prepareSupportChatClaimBeforeSignIn).

  @override
  Future<void> verifyCode({required String email, required String code}) async {
    await prepareSupportChatClaimBeforeSignIn(_supabase);
    await _supabase.auth.verifyOTP(
      email: email,
      token: code,
      // `email` covers both templates the flow can produce: `magiclink` for a
      // returning rider and `signup` for one Supabase just created.
      type: OtpType.email,
    );
  }

  @override
  Future<void> signInWithPassword({required String email, required String password}) async {
    await prepareSupportChatClaimBeforeSignIn(_supabase);
    await _supabase.auth.signInWithPassword(email: email, password: password);
  }
}
