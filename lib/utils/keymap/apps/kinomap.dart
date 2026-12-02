import 'package:bike_control/utils/keymap/apps/supported_app.dart';

import '../keymap.dart';

/// Kinomap (https://www.kinomap.com).
///
/// Kinomap pairs its trainer over Bluetooth only: its help center documents
/// Bluetooth (FTMS or the brand's own protocol) and nothing over Wi-Fi /
/// Direct Connect, and it takes no Zwift controller, OpenBikeControl or
/// shortcut input. So [connections] is empty and [virtualShiftingTransports]
/// is Bluetooth alone.
///
/// The one arrangement that works is Kinomap on a second device pairing the
/// Bridge as its Bluetooth trainer while BikeControl does the virtual
/// shifting. Offering no controller connection also keeps the Zwift
/// controller emulation off: its "KICKR BIKE PRO" advertisement would replace
/// the Bridge's FTMS one, and Kinomap would find no trainer to pair.
class Kinomap extends SupportedApp {
  @override
  List<(AppConnectionMethod, ConnectionSupport)> get connections => const [];

  @override
  Set<TrainerConnectionType> get virtualShiftingTransports => const {TrainerConnectionType.bluetooth};

  @override
  bool get acceptsSimulatedInput => false;

  @override
  String? get officialUrl => 'https://www.kinomap.com';

  Kinomap()
    : super(
        name: 'Kinomap',
        packageName: 'Kinomap',
        officialIntegration: false,
        keymap: Keymap(keyPairs: []),
      );
}
