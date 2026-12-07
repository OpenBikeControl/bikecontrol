import 'package:bike_control/pages/home/store_base_sign_in_banner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 6, 12);

  bool shows({
    bool store = true,
    bool base = true,
    bool loggedIn = false,
    DateTime? snoozedUntil,
  }) => StoreBaseSignInBanner.shows(
    isMicrosoftStoreBuild: store,
    basePurchased: base,
    isLoggedIn: loggedIn,
    snoozedUntil: snoozedUntil,
    now: now,
  );

  test('asks a signed-out Microsoft Store buyer to sign in', () {
    expect(shows(), isTrue);
  });

  test('stays away once signed in, without Base, or off the Store build', () {
    expect(shows(loggedIn: true), isFalse);
    expect(shows(base: false), isFalse);
    expect(shows(store: false), isFalse);
  });

  test('"Later" hides it until the snooze ends', () {
    expect(shows(snoozedUntil: now.add(const Duration(days: 1))), isFalse);
    expect(shows(snoozedUntil: now), isTrue);
    expect(shows(snoozedUntil: now.subtract(const Duration(days: 1))), isTrue);
  });
}
