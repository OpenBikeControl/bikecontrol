// A Base bought in the Microsoft Store reaches the account only when the app
// asks the Store at sign-in (ms-store-sync). Once the listing is free, a buyer
// on a new PC has nothing local that says Base, so the app must ask anyway:
// the backend only counts licences acquired before the listing went free.
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool syncs({bool store = true, bool base = false, bool free = false}) =>
      IAPManager.syncsStoreBaseOnSignIn(isMicrosoftStoreBuild: store, basePurchased: base, storeListingIsFree: free);

  test('a paid listing asks the Store for a rider who owns Base', () => expect(syncs(base: true), isTrue));

  test('a paid listing skips a rider in the trial', () => expect(syncs(), isFalse));

  test('a free listing asks the Store for a rider without Base on this PC', () {
    expect(syncs(free: true), isTrue);
  });

  test('a free listing asks the Store for a rider who owns Base', () => expect(syncs(base: true, free: true), isTrue));

  test('the Windows download never asks the Store', () {
    expect(syncs(store: false, base: true, free: true), isFalse);
  });
}
