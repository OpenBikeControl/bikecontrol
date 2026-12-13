// The zone chip on a small Power tile: beside the reading, never under it.
import 'package:bike_control/pages/companion/companion_info_tile.dart';
import 'package:bike_control/pages/companion/companion_layout.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../helpers/live_trainer.dart';
import '../../widget_snapshot.dart';

Future<void> main() async {
  await ensureSnapshotHarness();

  setUp(() => core.rides.prefs.setFtpWatts(250));
  tearDown(() => core.rides.prefs.setFtpWatts(null));

  final chip = find.byKey(const ValueKey('companion-zone-chip'));
  final bar = find.byKey(const ValueKey('companion-zone-bar'));
  final reading = find.byKey(const ValueKey('companion-info-power'));
  final tile = find.byType(CompanionInfoTile);

  Future<void> render(WidgetTester tester, Size size, {int watts = 0}) async {
    final (proxy: _, :definition) = attachLiveTrainer(register: false);
    definition.setExternalPower(watts);
    await captureWidget(
      tester,
      name: 'companion_power_tile_${size.width.round()}x${size.height.round()}',
      width: size.width,
      height: size.height,
      padding: const EdgeInsets.all(16),
      settle: false,
      builder: (_) => SizedBox.fromSize(
        size: size,
        child: CompanionInfoTile(kind: CompanionTileKind.power, definition: definition),
      ),
    );
  }

  // An iPhone in landscape, as a rider sent it.
  testWidgets('a low tile keeps the stacked layout and gives up the zone bar first', (tester) async {
    await render(tester, const Size(112, 67));
    expect(tester.takeException(), isNull);
    expect(bar, findsNothing);
    expect(tester.getRect(chip).bottom, lessThanOrEqualTo(tester.getRect(reading).top));
    expect(tester.getRect(reading).height, greaterThanOrEqualTo(28));
  });

  testWidgets('a tall tile has the chip and the bar', (tester) async {
    await render(tester, const Size(150, 110));
    expect(chip, findsOneWidget);
    expect(bar, findsOneWidget);
  });

  testWidgets('a flat, wide tile has the chip beside the reading', (tester) async {
    await render(tester, const Size(220, 44), watts: 214);
    expect(chip, findsOneWidget);
    expect(tester.getRect(chip).right, lessThanOrEqualTo(tester.getRect(reading).left));
  });

  // Down to two of twelve columns on a small phone.
  for (final size in const [
    Size(170, 44),
    Size(150, 44),
    Size(130, 44),
    Size(112, 44),
    Size(112, 56),
    Size(80, 44),
    Size(54, 44),
    Size(54, 67),
    Size(54, 110),
  ]) {
    testWidgets('${size.width.round()}×${size.height.round()}: nothing overlaps or overflows', (tester) async {
      await render(tester, size, watts: 214);
      expect(tester.takeException(), isNull);
      final readingRect = tester.getRect(reading);
      final tileRect = tester.getRect(tile).inflate(0.5);
      expect(tileRect.contains(readingRect.topLeft) && tileRect.contains(readingRect.bottomRight), isTrue);
      expect(readingRect.width, greaterThan(20));
      if (chip.evaluate().isNotEmpty) {
        expect(tester.getRect(chip).overlaps(readingRect), isFalse);
      }
    });
  }
}
