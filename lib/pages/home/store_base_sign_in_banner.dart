import 'package:bike_control/pages/plan/plan_account_page.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Home banner for a rider who bought Base in the Microsoft Store and isn't
/// signed in. Once the Store listing is free, the app licence no longer
/// proves the purchase: only the flag on this PC does, and that is gone on a
/// new PC or after a reinstall. Signing in records the purchase on the
/// account (`ms-store-sync`), which survives both.
///
/// "Later" hides it for [snooze]; signing in clears it for good. Renders
/// nothing (no gap either) otherwise.
class StoreBaseSignInBanner extends StatefulWidget {
  const StoreBaseSignInBanner({super.key});

  static const String snoozedUntilKey = 'store_base_sign_in_snoozed_until';
  static const Duration snooze = Duration(days: 14);

  /// Whether the banner shows.
  @visibleForTesting
  static bool shows({
    required bool isMicrosoftStoreBuild,
    required bool basePurchased,
    required bool isLoggedIn,
    required DateTime? snoozedUntil,
    required DateTime now,
  }) {
    if (!isMicrosoftStoreBuild || !basePurchased || isLoggedIn) return false;
    return snoozedUntil == null || !now.isBefore(snoozedUntil);
  }

  @override
  State<StoreBaseSignInBanner> createState() => _StoreBaseSignInBannerState();
}

class _StoreBaseSignInBannerState extends State<StoreBaseSignInBanner> {
  final IAPManager _iap = IAPManager.instance;

  /// Signing in refreshes the entitlements; a restore flips the purchase flag.
  late final Listenable _iapState = Listenable.merge([_iap.entitlements, _iap.isPurchased]);

  DateTime? get _snoozedUntil {
    final raw = core.settings.prefs.getString(StoreBaseSignInBanner.snoozedUntilKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> _later() async {
    final until = DateTime.now().add(StoreBaseSignInBanner.snooze);
    await core.settings.prefs.setString(StoreBaseSignInBanner.snoozedUntilKey, until.toIso8601String());
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _iapState,
      builder: (context, _) {
        final shows = StoreBaseSignInBanner.shows(
          isMicrosoftStoreBuild: _iap.isMicrosoftStoreBuild,
          basePurchased: _iap.isPurchased.value,
          isLoggedIn: _iap.isLoggedIn,
          snoozedUntil: _snoozedUntil,
          now: DateTime.now(),
        );
        if (!shows) return const SizedBox.shrink();

        final theme = Theme.of(context);
        final l = context.i18n;

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            decoration: ShapeDecoration(
              color: theme.colorScheme.card,
              shadows: bkCardShadow(context),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: theme.colorScheme.border),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(LucideIcons.userRoundCheck, size: 19, color: bkAccentText(context)),
                      ),
                      const Gap(12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              l.storeBaseSignInTitle,
                              style: context.typography.base.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const Gap(2),
                            Text(
                              l.storeBaseSignInBody,
                              style: context.typography.xSmall.copyWith(
                                fontWeight: FontWeight.w500,
                                color: theme.colorScheme.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Gap(12),
                  Row(
                    children: [
                      Button.primary(
                        style: const ButtonStyle.primary(size: ButtonSize.small),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (c) => const PlanAccountPage()),
                        ),
                        child: Text(l.signIn),
                      ),
                      const Gap(8),
                      Button.ghost(
                        style: const ButtonStyle.ghost(size: ButtonSize.small),
                        onPressed: _later,
                        child: Text(l.storeBaseSignInLater),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
