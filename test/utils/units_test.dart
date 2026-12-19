import 'dart:io';

import 'package:bike_control/utils/system_measurement.dart';
import 'package:bike_control/utils/units.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  unitSystemOfTests();

  group('unitSystemFor', () {
    test('en_US is imperial', () {
      expect(unitSystemFor(const Locale('en', 'US')), UnitSystem.imperial);
    });

    test('en_LR (Liberia) is imperial', () {
      expect(unitSystemFor(const Locale('en', 'LR')), UnitSystem.imperial);
    });

    test('my_MM (Myanmar) is imperial', () {
      expect(unitSystemFor(const Locale('my', 'MM')), UnitSystem.imperial);
    });

    test('de_DE is metric', () {
      expect(unitSystemFor(const Locale('de', 'DE')), UnitSystem.metric);
    });

    test('en_GB is metric (UK uses km internally despite mph on roads)', () {
      expect(unitSystemFor(const Locale('en', 'GB')), UnitSystem.metric);
    });

    test('locale without country code defaults to metric', () {
      expect(unitSystemFor(const Locale('en')), UnitSystem.metric);
    });
  });

  group('UnitSystem conversions', () {
    test('metric is identity', () {
      expect(UnitSystem.metric.fromKph(40), 40);
      expect(UnitSystem.metric.fromKm(10), 10);
      expect(UnitSystem.metric.fromKg(75), 75);
    });

    test('imperial converts kph to mph', () {
      expect(UnitSystem.imperial.fromKph(40), closeTo(24.85, 0.01));
    });

    test('imperial converts km to miles', () {
      expect(UnitSystem.imperial.fromKm(10), closeTo(6.21, 0.01));
    });

    test('imperial converts kg to pounds', () {
      expect(UnitSystem.imperial.fromKg(75), closeTo(165.35, 0.01));
    });

    test('imperial round-trips weight back to kg', () {
      const kg = 75.0;
      final lb = UnitSystem.imperial.fromKg(kg);
      expect(UnitSystem.imperial.toKgFromDisplay(lb), closeTo(kg, 0.0001));
    });

    test('symbols match unit system', () {
      expect(UnitSystem.metric.speedSymbol, 'km/h');
      expect(UnitSystem.imperial.speedSymbol, 'mph');
      expect(UnitSystem.metric.distanceSymbol, 'km');
      expect(UnitSystem.imperial.distanceSymbol, 'mi');
      expect(UnitSystem.metric.weightSymbol, 'kg');
      expect(UnitSystem.imperial.weightSymbol, 'lb');
    });
  });
}

void unitSystemOfTests() {
  // The app's own locale is language-only (en, de, …): Flutter resolves the
  // device's en_US to the supported `en`, which carries no region. The unit
  // system has to come from the device's region instead.
  Future<UnitSystem> resolve(WidgetTester tester, {required Locale device, required Locale app}) async {
    tester.platformDispatcher.localeTestValue = device;
    tester.platformDispatcher.localesTestValue = [device];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    late UnitSystem result;
    await tester.pumpWidget(
      Localizations(
        locale: app,
        delegates: const [DefaultWidgetsLocalizations.delegate],
        child: Builder(
          builder: (context) {
            result = unitSystemOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    return result;
  }

  group('unitSystemOf', () {
    testWidgets('a US device is imperial although the app locale is just en', (tester) async {
      expect(await resolve(tester, device: const Locale('en', 'US'), app: const Locale('en')), UnitSystem.imperial);
    });

    testWidgets('a German device is metric with the app in English', (tester) async {
      expect(await resolve(tester, device: const Locale('de', 'DE'), app: const Locale('en')), UnitSystem.metric);
    });

    testWidgets('the metric setting wins over an English (US) device language', (tester) async {
      debugSystemUsesMetric = () => true;
      addTearDown(() => debugSystemUsesMetric = null);
      expect(await resolve(tester, device: const Locale('en', 'US'), app: const Locale('en')), UnitSystem.metric);
    });

    testWidgets('the US setting wins over an English (Australia) device language', (tester) async {
      debugSystemUsesMetric = () => false;
      addTearDown(() => debugSystemUsesMetric = null);
      expect(await resolve(tester, device: const Locale('en', 'AU'), app: const Locale('en')), UnitSystem.imperial);
    });
  });

  test('the measurement system can be read from the operating system', () {
    expect(readSystemUsesMetric(), isNotNull);
  }, skip: !(Platform.isMacOS || Platform.isWindows));
}
