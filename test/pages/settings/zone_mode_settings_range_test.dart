import 'package:bike_control/pages/settings/zone_mode_settings_page.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widget_snapshot.dart';

/// Turning a limit on after the other one moved past it never saves an
/// inverted range.
Future<void> main() async {
  await ensureSnapshotHarness();

  Future<ZoneModeController> zoneWith(ZoneModeConfig config) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ZoneModeController(() => prefs, ftpWatts: () => 250, proEnabled: () => true);
    await c.update((_) => config);
    return c;
  }

  Future<void> toggle(WidgetTester tester, String row) async {
    await tester.tap(find.descendant(of: find.byKey(ValueKey(row)), matching: find.byType(Switch)));
    await tester.pumpAndSettle();
  }

  testWidgets('the floor switched on under a lowered ceiling lands under it', (tester) async {
    final zone = await zoneWith(
      const ZoneModeConfig(enabled: true, floorOn: false, ceilingOn: true, floorW: 200, ceilingW: 150),
    );
    await captureWidget(
      tester,
      name: 'zone_settings_floor_on_under_ceiling',
      width: 390,
      height: 940,
      padding: EdgeInsets.zero,
      builder: (_) => ZoneModeSettingsPage(controller: zone, proxyOnly: false),
    );
    await toggle(tester, 'zone-floor');
    final c = zone.config;
    expect(c.floorOn, isTrue);
    expect(c.ceilingW - c.floorW, greaterThanOrEqualTo(ZoneModeConfig.minGapW));
    expect(zone.range, isNotNull);
  });

  testWidgets('the ceiling switched on over a raised floor lands over it', (tester) async {
    final zone = await zoneWith(
      const ZoneModeConfig(enabled: true, floorOn: true, ceilingOn: false, floorW: 300, ceilingW: 250),
    );
    await captureWidget(
      tester,
      name: 'zone_settings_ceiling_on_over_floor',
      width: 390,
      height: 940,
      padding: EdgeInsets.zero,
      builder: (_) => ZoneModeSettingsPage(controller: zone, proxyOnly: false),
    );
    await toggle(tester, 'zone-ceiling');
    final c = zone.config;
    expect(c.ceilingOn, isTrue);
    expect(c.ceilingW - c.floorW, greaterThanOrEqualTo(ZoneModeConfig.minGapW));
  });
}
