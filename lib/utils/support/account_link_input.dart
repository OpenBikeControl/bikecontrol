/// What a chat message that is *only* an email address or a sign-in code
/// really is: input meant for the "Get the reply" card, typed into the chat
/// composer by mistake. Riders kept sending these to support as messages
/// instead of entering them in the card.
sealed class AccountLinkInput {
  const AccountLinkInput();
}

class AccountLinkEmail extends AccountLinkInput {
  final String email;
  const AccountLinkEmail(this.email);
}

class AccountLinkCode extends AccountLinkInput {
  final String code;
  const AccountLinkCode(this.code);
}

final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

/// Supabase email OTPs are 6 digits; riders paste them as "123 456" too.
final _code = RegExp(r'^\d{6}$');

/// Null for anything that reads like an actual message.
AccountLinkInput? classifyAccountLinkInput(String text) {
  final trimmed = text.trim();
  if (_email.hasMatch(trimmed)) return AccountLinkEmail(trimmed);
  final digits = trimmed.replaceAll(RegExp(r'[\s-]'), '');
  if (_code.hasMatch(digits)) return AccountLinkCode(digits);
  return null;
}
