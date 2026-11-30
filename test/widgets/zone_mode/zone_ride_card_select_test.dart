import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/live_trainer.dart';
import '../../widget_snapshot.dart';

/// Ride's SIM | ZONE | ERG while Zone mode holds a limit.
Future<void> main() async {
  await ensureSnapshotHarness();

  testWidgets('SIM during a hold hands back to the gears, not plain SIM', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final zone = ZoneModeController(() => prefs, ftpWatts: () => 250, proEnabled: () => true);
    await zone.update(
      (_) => const ZoneModeConfig(enabled: true, floorOn: true, ceilingOn: true, floorW: 150, ceilingW: 220),
    );
    final definition = attachLiveTrainer(register: false).definition
      ..setTargetGear(10)
      ..setManualErgPower(150);
    expect(definition.trainerMode.value, TrainerMode.ergMode);
    zone.status.value = const ZoneModeStatus.enforcing(
      edge: ZoneEdge.floor,
      targetW: 150,
      remaining: Duration(seconds: 24),
    );
    // What the engine does on release: back to the mode the hold came from.
    zone.onRelease = () {
      definition.exitErgMode(toVirtualShifting: true);
      zone.status.value = const ZoneModeStatus.grace(remaining: Duration(seconds: 30));
    };

    await captureWidget(
      tester,
      name: 'zone_card_select_sim',
      width: 390,
      settle: false,
      builder: (_) => VirtualShiftingCard(
        definition: definition,
        trainerName: 'KICKR CORE',
        zoneMode: zone,
        onOpenSettings: () {},
        onOpenTrainer: () {},
      ),
    );
    await tester.tap(find.byKey(const ValueKey('ride-vs-mode-sim')));
    await tester.pump();

    expect(definition.trainerMode.value, TrainerMode.simModeVirtualShifting);
    expect(definition.currentGear.value, 10);
    expect(zone.config.enabled, isFalse);
  });
}
