// The rating/feedback prompt is for riders who paid for Base or Pro. A
// store's free Pro trial makes Pro active without anybody having paid.
import 'package:bike_control/models/subscription_term.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const trial = SubscriptionTerm(renewal: SubscriptionRenewal.trial);
  const renews = SubscriptionTerm(renewal: SubscriptionRenewal.renews);

  bool owns({bool base = false, bool pro = false, SubscriptionTerm? term, bool lifetime = false}) =>
      IAPManager.ownsPaidTierFor(basePurchased: base, proEnabled: pro, storeTerm: term, hasLifetimePro: () => lifetime);

  test('a free rider owns nothing', () => expect(owns(), isFalse));

  test('Base bought outright counts', () => expect(owns(base: true), isTrue));

  test('a paid Pro subscription counts', () => expect(owns(pro: true, term: renews), isTrue));

  test('Pro without a store record (bought elsewhere) counts', () => expect(owns(pro: true), isTrue));

  test('a store free trial of Pro does not count', () => expect(owns(pro: true, term: trial), isFalse));

  test('a store trial beside Base bought outright still counts', () {
    expect(owns(base: true, pro: true, term: trial), isTrue);
  });

  test('a store trial beside Pro bought once still counts', () {
    expect(owns(pro: true, term: trial, lifetime: true), isTrue);
  });
}
