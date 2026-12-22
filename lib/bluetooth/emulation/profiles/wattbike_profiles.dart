import 'package:universal_ble/universal_ble.dart';

import '../emulated_ble_platform.dart';
import '../emulated_peripherals.dart';
import '../emulation_profile.dart';

// Wattbike Atom: the bike's own service (notify + write) next to its trainer
// services. Detection is by NAME.
const _serviceUuid = 'b4cc1223-bc02-4cae-adb9-1217ad2860d1';
const _notifyUuid = 'b4cc1224-bc02-4cae-adb9-1217ad2860d1';
const _writeUuid = 'b4cc1225-bc02-4cae-adb9-1217ad2860d1';

/// The write characteristic, for tests asserting it is left alone.
const wattbikeAtomWriteCharacteristicUuid = _writeUuid;

const wattbikeAction = 0x01;
const wattbikePlus = 0x02;
const wattbikeMinus = 0x04;

const wattbikeClick = 0x01;
const wattbikeDoubleClick = 0x02;
const wattbikeLongPress = 0x04;

/// `[sequence, model, command, payload…]`, padded to 20 bytes.
List<int> _frame(int command, List<int> payload) => [
  0x10,
  0x07,
  command,
  ...payload,
  ...List.filled(17 - payload.length, 0),
];

/// A shifter button event: which button, and how it was pressed.
List<int> wattbikeButtonFrame(int button, int press) => _frame(0xC9, [button, press]);

/// The bike's own gear.
List<int> wattbikeGearFrame(int gear) => _frame(0xB6, [gear]);

/// A Wattbike Atom: one peripheral that is both a smart trainer (the FTMS +
/// Cycling Power GATT of [buildFtmsTrainer]) and the host of its shifters.
FakePeripheral buildWattbikeAtom({String deviceId = 'emulated:wattbike-atom', String name = 'WattbikeAtom12345'}) {
  final peripheral = buildFtmsTrainer(deviceId: deviceId, name: name);
  peripheral.advertisedServices.clear();
  peripheral.services.add(
    BleService(_serviceUuid, [
      bleChar(_notifyUuid, [CharacteristicProperty.notify]),
      bleChar(_writeUuid, [CharacteristicProperty.read, CharacteristicProperty.write]),
    ]),
  );
  return peripheral;
}

final wattbikeAtomProfile = EmulationProfile(
  name: 'Wattbike Atom (trainer + shifters)',
  category: EmulationCategory.controller,
  build: buildWattbikeAtom,
  inputs: (session) => [
    for (final entry in const {'Action': wattbikeAction, 'Plus': wattbikePlus, 'Minus': wattbikeMinus}.entries)
      EmulatedButton(
        entry.key,
        onDown: () => session.notify(_notifyUuid, wattbikeButtonFrame(entry.value, wattbikeClick)),
        onUp: () {},
      ),
  ],
);
