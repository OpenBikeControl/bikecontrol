import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/services/entitlements_service.dart';
import 'package:bike_control/utils/core.dart';
import 'dart:async';

import 'package:bike_control/utils/auth/account_session.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/iap/ms_store_collections_sync.dart';
import 'package:bike_control/utils/iap/ms_store_listing.dart';
import 'package:bike_control/utils/iap/stripe_checkout_flow.dart';
import 'package:bike_control/utils/iap/windows_stripe_service.dart';
import 'package:bike_control/utils/windows_store_environment.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show HttpMethod;
import 'package:windows_iap/windows_iap.dart';

/// Windows-specific IAP service for Microsoft Store purchases and server-side sync.
class WindowsIAPService {
  static const String productId = '9NP42GS03Z26';
  static const int trialDays = 7;
  static const int dailyCommandLimit = IAPManager.freeDailyCommandLimit;

  static const String _purchaseStatusKey = 'iap_purchase_status_2';
  static const String _boughtBefore50 = 'iap_bought_before_50';
  static const String _dailyCommandCountKey = 'iap_daily_command_count';
  static const String _lastCommandDateKey = 'iap_last_command_date';

  final FlutterSecureStorage _prefs;
  final EntitlementsService _entitlementsService;
  late final StripeCheckoutFlow _checkout = StripeCheckoutFlow(
    stripe: WindowsStripeService(core.supabase),
    platform: 'windows',
    returnUrls: StripeReturnUrls.appLink,
    loginRequiredBody: (l10n) => l10n.loginRequiredWindowsBody,
    storeId: _windowsIapPlugin.getStoreId,
  );

  /// Records a Base bought in the Microsoft Store on the account, dated by
  /// the Store (Microsoft Store build only), for cross-platform promotions.
  late final MsStoreCollectionsSync storeCollections = MsStoreCollectionsSync(
    currentUserId: () {
      final user = core.supabase.auth.currentSession?.user;
      return hasAccount(user) ? user!.id : null;
    },
    requestTicket: () async {
      final data = await _invokeStoreSync({'action': 'ticket'});
      return (serviceTicket: data['serviceTicket'] as String, publisherUserId: data['publisherUserId'] as String);
    },
    collectionsIdKey: _windowsIapPlugin.getCustomerCollectionsIdKey,
    submitKey: (key) async {
      final data = await _invokeStoreSync({'action': 'sync', 'collectionsIdKey': key});
      core.connection.signalNotification(LogNotification('Microsoft Store Base on account: ${data['base']}'));
      return data['base'] as String? ?? 'none';
    },
    refreshEntitlements: () => _entitlementsService.refresh(force: true),
    readFlag: (key) => _prefs.read(key: key),
    writeFlag: (key, value) => _prefs.write(key: key, value: value),
  );

  Future<Map<String, dynamic>> _invokeStoreSync(Map<String, dynamic> body) async {
    final response = await core.supabase.functions.invoke('ms-store-sync', method: HttpMethod.post, body: body);
    return Map<String, dynamic>.from(response.data as Map);
  }

  bool _isInitialized = false;

  /// What the Microsoft Store charges for the app (unknown on the Windows
  /// download, which never asks).
  MsStoreListing listing = MsStoreListing.unknown;

  /// The Store listing is free: Base is sold through Stripe, as on the
  /// Windows download, and the app's licence no longer means Base.
  bool get storeListingIsFree => listing == MsStoreListing.free;

  late final MsStoreListingCheck _listingCheck = MsStoreListingCheck(
    basePrice: _windowsIapPlugin.getAppBasePrice,
    readFlag: (key) => _prefs.read(key: key),
    writeFlag: (key, value) => _prefs.write(key: key, value: value),
  );

  String? _lastCommandDate;
  int? _dailyCommandCount;

  final _windowsIapPlugin = WindowsIap();

  WindowsIAPService(
    this._prefs, {
    required EntitlementsService entitlementsService,
  }) : _entitlementsService = entitlementsService;

  /// Initialize the Windows IAP service
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      await _checkExistingPurchase();

      _lastCommandDate = await _prefs.read(key: _lastCommandDateKey);
      _dailyCommandCount = int.tryParse(await _prefs.read(key: _dailyCommandCountKey) ?? '0');
      _isInitialized = true;
    } catch (e, s) {
      recordError(e, s, context: 'Initializing');
      debugPrint('Failed to initialize Windows IAP: $e');
      _isInitialized = true;
    }
  }

  /// Re-reads the purchase state (entitlements, stored status, Store licence).
  Future<void> recheckPurchase() => _checkExistingPurchase();

  /// Check if the user has already purchased the app
  Future<void> _checkExistingPurchase() async {
    if (!IAPManager.instance.isOutsideStoreWindowsBuild && !storeListingIsFree) {
      listing = await _listingCheck.check();
      core.connection.signalNotification(LogNotification('Microsoft Store listing: ${listing.name}'));
    }

    if (_entitlementsService.hasActive(IAPManager.fullVersionProductKey) &&
        IAPManager.instance.sellsBaseThroughStripe) {
      IAPManager.instance.isPurchased.value = true;
      return;
    }

    if (_entitlementsService.hasActive(IAPManager.premiumMonthlyProductKey)) {
      IAPManager.instance.isPurchased.value = true;
      return;
    }

    hasPurchasedBefore50 = (await _prefs.read(key: _boughtBefore50)) == 'true';

    final storedStatus = await _prefs.read(key: _purchaseStatusKey);
    core.connection.signalNotification(LogNotification('Is purchased status: $storedStatus'));
    // Written while the Store listing was paid: riders who bought the app
    // keep Base after it went free.
    if (storedStatus == "true") {
      IAPManager.instance.isPurchased.value = true;
      return;
    }

    // A free listing hands every install a full licence and has no Store
    // trial: Base is bought through Stripe, and without it the daily limit
    // of the Windows download applies.
    if (storeListingIsFree) {
      trialDaysRemaining = 0;
      IAPManager.instance.isPurchased.value = false;
      return;
    }

    final trial = await _windowsIapPlugin.getTrialStatusAndRemainingDays();
    core.connection.signalNotification(LogNotification('Trial status: $trial'));
    final trialEndDate = trial.remainingDays;
    if (trial.isTrial && trialEndDate.isNotEmpty && !trialEndDate.contains("?")) {
      try {
        trialDaysRemaining = DateTime.parse(trialEndDate).difference(DateTime.now()).inDays;
      } catch (e) {
        core.connection.signalNotification(LogNotification('Error parsing trial end date: $e'));
        trialDaysRemaining = 0;
      }
    } else {
      final isStorePackaged = await WindowsStoreEnvironment.isPackaged();
      trial.isActive = isStorePackaged;
      trialDaysRemaining = 0;
    }

    if (licenceGrantsBase(
      listing: listing,
      licenceActive: trial.isActive,
      isTrial: trial.isTrial,
      trialDaysRemaining: trialDaysRemaining,
    )) {
      IAPManager.instance.isPurchased.value = true;
      await _prefs.write(key: _purchaseStatusKey, value: "true");
    } else {
      IAPManager.instance.isPurchased.value = false;
    }
  }

  /// Whether the app's Store licence is Base: a full (not trial) licence,
  /// and only from a listing known to be paid. A free listing gives everyone
  /// a full licence, and while the Store can't say, the licence may be one.
  @visibleForTesting
  static bool licenceGrantsBase({
    required MsStoreListing listing,
    required bool licenceActive,
    required bool isTrial,
    required int trialDaysRemaining,
  }) => listing == MsStoreListing.paid && licenceActive && !isTrial && trialDaysRemaining <= 0;

  /// Purchase and then sync subscription state to Supabase.
  Future<void> purchaseFullVersion() async {
    try {
      final status = await _windowsIapPlugin.makePurchase(productId);
      if (status == StorePurchaseStatus.succeeded || status == StorePurchaseStatus.alreadyPurchased) {
        IAPManager.instance.isPurchased.value = true;
        await _prefs.write(key: _purchaseStatusKey, value: "true");
        if (!IAPManager.instance.isOutsideStoreWindowsBuild) unawaited(storeCollections.sync());
        buildToast(
          title: AppLocalizations.current.purchaseSuccessfulTitle,
          subtitle: AppLocalizations.current.purchaseSuccessfulBody,
        );
      }
    } catch (e, s) {
      recordError(e, s, context: 'Purchasing on Windows');
      debugPrint('Error purchasing on Windows: $e');
    }
  }

  /// Check if the trial period has started
  bool get hasTrialStarted => trialDaysRemaining >= 0;

  /// Get the number of days remaining in the trial
  int trialDaysRemaining = 0;

  bool hasPurchasedBefore50 = false;

  /// Check if the trial has expired
  bool get isTrialExpired {
    if (IAPManager.instance.isProEnabled) {
      return false;
    }
    return !IAPManager.instance.isPurchased.value && hasTrialStarted && trialDaysRemaining <= 0;
  }

  /// Get the number of commands executed today
  int get dailyCommandCount {
    final lastDate = _lastCommandDate;
    final today = DateTime.now().toIso8601String().split('T')[0];

    if (lastDate != today) {
      return 0;
    }

    return _dailyCommandCount ?? 0;
  }

  /// Increment the daily command count
  Future<void> incrementCommandCount() async {
    final today = DateTime.now().toIso8601String().split('T')[0];
    final lastDate = _lastCommandDate;

    if (lastDate != today) {
      _lastCommandDate = today;
      _dailyCommandCount = 1;
      await _prefs.write(key: _lastCommandDateKey, value: today);
      await _prefs.write(key: _dailyCommandCountKey, value: "1");
    } else {
      final count = _dailyCommandCount ?? 0;
      _dailyCommandCount = count + 1;
      await _prefs.write(key: _dailyCommandCountKey, value: _dailyCommandCount.toString());
    }
  }

  /// Check if the user can execute a command
  bool get canExecuteCommand {
    if (IAPManager.instance.isProEnabled || IAPManager.instance.isPurchased.value) return true;
    if (!isTrialExpired) return true;
    return dailyCommandCount < dailyCommandLimit;
  }

  /// Get the number of commands remaining today (for free tier after trial)
  int get commandsRemainingToday {
    if (IAPManager.instance.isProEnabled || IAPManager.instance.isPurchased.value || !isTrialExpired) {
      return -1;
    }
    final remaining = dailyCommandLimit - dailyCommandCount;
    return remaining > 0 ? remaining : 0;
  }

  /// Dispose the service
  void dispose() {}

  void reset() {
    _prefs.deleteAll();
  }

  /// Check if user is logged in (required for Stripe on Windows)
  bool get isLoggedIn => _checkout.isLoggedIn;

  /// Resume a checkout deferred by the login gate, now that login has finished.
  Future<void> resumePendingPurchaseAfterLogin({required bool isAlreadyPro, bool hasBase = false}) =>
      _checkout.resumePendingPurchaseAfterLogin(isAlreadyPro: isAlreadyPro, hasBase: hasBase);

  /// See [StripeCheckoutFlow.checkoutToResume].
  static String? checkoutToResume({
    required String? pending,
    required bool isLoggedIn,
    required bool isAlreadyPro,
  }) => StripeCheckoutFlow.checkoutToResume(pending: pending, isLoggedIn: isLoggedIn, isAlreadyPro: isAlreadyPro);

  /// Start Stripe Checkout to purchase a subscription
  /// Shows a dialog if user is not logged in
  Future<void> purchaseSubscription(BuildContext context, {bool yearly = false}) =>
      _checkout.purchase(context, yearly ? 'yearly' : 'monthly');

  /// Start Stripe Checkout to buy Pro once (one-time payment).
  Future<void> purchaseProLifetime(BuildContext context) => _checkout.purchase(context, 'pro_lifetime');

  /// Start Stripe Checkout to purchase the full version (one-time payment)
  /// Shows a dialog if user is not logged in
  Future<void> purchaseFullVersionViaStripe(BuildContext context) => _checkout.purchase(context, 'full');

  /// Open Stripe Billing Portal to manage subscription
  /// Returns false if user has no Stripe customer (should hide button in this case)
  Future<bool> openBillingPortal(BuildContext context) => _checkout.openBillingPortal(context);

  /// Check if user has a Stripe customer record
  Future<bool> hasStripeCustomer() => _checkout.hasStripeCustomer();

  Future<void> setBoughtBefore50() async {
    hasPurchasedBefore50 = true;
    await _prefs.write(key: _boughtBefore50, value: 'true');
  }
}
