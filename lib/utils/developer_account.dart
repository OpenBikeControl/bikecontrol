/// Supabase user ids of the developer's own accounts. They get the developer
/// tools in release builds too, and keep every log line of the last minutes
/// for the support chat (see [Connection.setFullLogCapture]).
const _developerAccounts = {'313d60a1-a2f2-4021-a722-458b091a52ee'};

/// Whether [userId] is one of the developer's own accounts.
bool isDeveloperAccount(String? userId) => userId != null && _developerAccounts.contains(userId);
