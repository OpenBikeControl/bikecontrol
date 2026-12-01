class Entitlement {
  final String productKey;
  final String status;
  final DateTime? activeUntil;
  final String source;

  const Entitlement({
    required this.productKey,
    required this.status,
    required this.activeUntil,
    required this.source,
  });

  bool get isActive => isActiveAt(DateTime.now());

  /// RevenueCat stores a promotional grant under `rc_promo_<entitlement>_<duration>`.
  static const String _promoPrefix = 'rc_promo_';

  /// The one-time Pro purchase, same id on every store and Stripe.
  static const String proLifetimeProductKey = 'pro_lifetime';

  /// Base bought through Stripe (both Windows builds once the Microsoft
  /// Store listing is free; Linux has Base for free).
  static const String fullVersionProductKey = 'full_version';

  /// Base bought in the Microsoft Store while the app was paid there,
  /// recorded by `ms-store-sync` (which ignores licences acquired after the
  /// listing went free).
  static const String msStoreBaseProductKey = 'ms_store_base';

  /// Granted by the backend (never stored) for a Base bought during a
  /// cross-platform promotion: unlocks Base on every platform the rider
  /// signs in on, not only the store it was bought in.
  static const String baseAnyPlatformProductKey = 'base_any_platform';

  /// Whether a row with [productKey] unlocks Pro: a monthly or yearly
  /// subscription, the one-time [proLifetimeProductKey], or a promotional Pro
  /// grant from RevenueCat (`rc_promo_pro_weekly`, `rc_promo_pro_lifetime`, ...).
  static bool isProProductKey(String productKey) =>
      productKey == 'premium_monthly' ||
      productKey == 'premium_yearly' ||
      productKey == proLifetimeProductKey ||
      productKey.startsWith('${_promoPrefix}pro_');

  bool get isPro => isProProductKey(productKey);

  /// Store and Stripe rows are kept current by webhooks, and their
  /// `activeUntil` can lag a renewal, so only their status counts. Nothing
  /// flips a manual grant's status, so it ends at its `activeUntil`; a
  /// promotional grant never renews, so it ends there too.
  bool isActiveAt(DateTime now) {
    if (status != 'active') return false; // || status == 'grace';
    final until = activeUntil;
    final endsAtActiveUntil = source == 'manual' || productKey.startsWith(_promoPrefix);
    if (endsAtActiveUntil && until != null && !until.isAfter(now)) return false;
    return true;
  }

  factory Entitlement.fromJson(Map<String, dynamic> json) {
    return Entitlement(
      productKey: json['product_key'] as String? ?? '',
      status: json['status'] as String? ?? 'expired',
      activeUntil: _parseDateTime(json['active_until']),
      source: json['source'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'product_key': productKey,
      'status': status,
      'active_until': activeUntil?.toIso8601String(),
      'source': source,
    };
  }

  static DateTime? _parseDateTime(dynamic value) {
    if (value is! String || value.isEmpty) {
      return null;
    }
    return DateTime.tryParse(value);
  }
}
