import 'package:bike_control/utils/iap/ms_store_listing.dart';
import 'package:bike_control/utils/iap/windows_iap_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Regression: on the Windows Stripe build the paywall's "Login Required" gate
  // was a dead end — the rider authenticated (email code or the external-browser
  // OAuth redirect) and the Stripe checkout never started. We now stash the
  // checkout the rider asked for and resume it once `signedIn` fires.
  // [checkoutToResume] is the pure decision behind that resume.
  group('WindowsIAPService.checkoutToResume', () {
    test('nothing pending never checks out', () {
      expect(
        WindowsIAPService.checkoutToResume(pending: null, isLoggedIn: true, isAlreadyPro: false),
        isNull,
      );
    });

    test('resumes the exact plan the rider started before logging in', () {
      for (final priceId in ['monthly', 'yearly', 'full']) {
        expect(
          WindowsIAPService.checkoutToResume(pending: priceId, isLoggedIn: true, isAlreadyPro: false),
          priceId,
        );
      }
    });

    test('a signed-in event without a live session does not check out', () {
      // e.g. a token refresh / sign-out race — never launch Stripe without auth.
      expect(
        WindowsIAPService.checkoutToResume(pending: 'yearly', isLoggedIn: false, isAlreadyPro: false),
        isNull,
      );
    });

    test('an already-Pro account is not charged again', () {
      // Logging into an account that is already entitled must not open checkout.
      expect(
        WindowsIAPService.checkoutToResume(pending: 'full', isLoggedIn: true, isAlreadyPro: true),
        isNull,
      );
    });
  });

  group('WindowsIAPService.licenceGrantsBase', () {
    bool grants(MsStoreListing listing, {bool active = true, bool trial = false, int days = 0}) =>
        WindowsIAPService.licenceGrantsBase(
          listing: listing,
          licenceActive: active,
          isTrial: trial,
          trialDaysRemaining: days,
        );

    test('a full licence from the paid listing is Base', () {
      expect(grants(MsStoreListing.paid), isTrue);
    });

    test('a trial or inactive licence is not Base', () {
      expect(grants(MsStoreListing.paid, trial: true, days: 3), isFalse);
      expect(grants(MsStoreListing.paid, active: false), isFalse);
    });

    test('once the listing is free, a full licence is not Base', () {
      expect(grants(MsStoreListing.free), isFalse);
    });

    test('while the Store cannot say what the listing costs, the licence is not Base', () {
      expect(grants(MsStoreListing.unknown), isFalse);
    });
  });
}
