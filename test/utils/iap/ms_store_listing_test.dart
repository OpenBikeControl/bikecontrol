import 'package:bike_control/utils/iap/ms_store_listing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('msStoreListingFromPrice', () {
    test('a price with a non-zero digit is paid', () {
      for (final price in [
        '5,99 €', r'$5.99', '£4.99', '6,29 €', 'CHF 6.00', '¥900', '10,00 zł',
        // The digits of the rider's region: Arabic-Indic, Persian, Devanagari.
        '٥٫٩٩ ر.س', '۵٫۹۹', '₹ ४९९',
      ]) {
        expect(msStoreListingFromPrice(price), MsStoreListing.paid, reason: price);
      }
    });

    test('a price without a non-zero digit is free, in any language', () {
      for (final price in [
        'Free',
        'Kostenlos',
        'Gratuit',
        'Gratis',
        'Bezpłatne',
        r'$0.00',
        '0,00 €',
        '免费',
        '٠٫٠٠ ر.س',
      ]) {
        expect(msStoreListingFromPrice(price), MsStoreListing.free, reason: price);
      }
    });

    test('an empty price is unknown', () {
      expect(msStoreListingFromPrice(''), MsStoreListing.unknown);
      expect(msStoreListingFromPrice('  '), MsStoreListing.unknown);
    });
  });

  group('MsStoreListingCheck', () {
    late Map<String, String> flags;
    late int priceCalls;

    MsStoreListingCheck check(Future<String> Function() price) => MsStoreListingCheck(
      basePrice: () {
        priceCalls++;
        return price();
      },
      readFlag: (key) async => flags[key],
      writeFlag: (key, value) async => flags[key] = value,
      onError: (_, _) {},
    );

    setUp(() {
      flags = {};
      priceCalls = 0;
    });

    test('a paid listing is not remembered: the next launch asks again', () async {
      expect(await check(() async => '5,99 €').check(), MsStoreListing.paid);
      expect(flags, isEmpty);
      expect(await check(() async => 'Free').check(), MsStoreListing.free);
      expect(priceCalls, 2);
    });

    test('a listing read as free on two launches is remembered and the Store is not asked again', () async {
      expect(await check(() async => 'Free').check(), MsStoreListing.free);
      expect(await check(() async => 'Free').check(), MsStoreListing.free);
      expect(await check(() async => throw Exception('offline')).check(), MsStoreListing.free);
      expect(priceCalls, 2);
    });

    test('one free reading is not remembered for good', () async {
      expect(await check(() async => 'Free').check(), MsStoreListing.free);
      expect(await check(() async => '5,99 €').check(), MsStoreListing.paid);
      expect(await check(() async => 'Free').check(), MsStoreListing.free);
      expect(flags[MsStoreListingCheck.freeFlagKey], isNull, reason: 'the paid reading started the count again');
      expect(await check(() async => '5,99 €').check(), MsStoreListing.paid);
    });

    test('a Store error is unknown, not paid', () async {
      expect(await check(() async => throw Exception('offline')).check(), MsStoreListing.unknown);
      expect(flags, isEmpty);
    });
  });
}
