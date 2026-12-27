import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/support_chat_service.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Self-serve erasure: asks first, then deletes the rider's support data —
/// with [SupportDeleteScope.account], the whole account, after which this
/// device is signed out. Shared by the support chat's menu and Plan & account,
/// so both ask and delete the same way. Returns whether anything was deleted.
Future<bool> confirmAndDeleteSupportData(
  BuildContext context,
  SupportDeleteScope scope,
  SupportChatService service,
) async {
  final i18n = context.i18n;
  final isAccount = scope == SupportDeleteScope.account;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: Text(isAccount ? i18n.supportDeleteAccountTitle : i18n.supportDeleteConversationTitle),
      content: Text(isAccount ? i18n.supportDeleteAccountBody : i18n.supportDeleteConversationBody),
      actions: [
        Button.ghost(
          onPressed: () => Navigator.of(dctx).pop(false),
          child: Text(i18n.cancel),
        ),
        Button.destructive(
          onPressed: () => Navigator.of(dctx).pop(true),
          child: Text(i18n.delete),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;

  try {
    await service.deleteSupportData(scope);
    if (isAccount) {
      // The auth user no longer exists server-side, so clear the local
      // session only — a global sign-out would just round-trip to a user
      // that is already gone.
      await service.client.auth.signOut(scope: SignOutScope.local);
    }
    buildToast(level: LogLevel.LOGLEVEL_INFO, title: i18n.supportDeleteSuccess);
    return true;
  } catch (e, s) {
    recordError(e, s, context: 'support.chat.delete');
    buildToast(level: LogLevel.LOGLEVEL_ERROR, title: i18n.supportDeleteFailed);
    return false;
  }
}
