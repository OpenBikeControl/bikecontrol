import 'dart:typed_data';

import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart' show Logger;
import 'package:universal_ble/universal_ble.dart';

import '../../devices/tacx/tacx_alpine_protocol.dart';
import '../../devices/tacx/tacx_neo_bike.dart';
import '../emulated_ble_platform.dart';
import '../emulated_peripherals.dart';
import '../emulation_profile.dart';

/// The gear tables the emulated bike answers with (teeth).
const tacxEmulatedFrontTable = [34, 50];
const tacxEmulatedRearTable = [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30];

/// A gear status frame carrying both gears.
List<int> tacxGearFrame({required int front, required int rear}) => [0x03, front, rear];

/// A button frame carrying both buttons.
List<int> tacxButtonFrame({required bool left, required bool right}) => [
  0x03,
  left ? 0x80 : 0x00,
  right ? 0x80 : 0x00,
];

/// Answers the gear table requests on the control point.
void autoRespondToTacxGearRequests(FakeUniversalBlePlatform ble, FakePeripheral peripheral) {
  peripheral.onWrite = (service, characteristic, value) {
    if (characteristic.toLowerCase() != TacxNeoBikeConstants.CONTROL_POINT_UUID || value.isEmpty) return;
    final table = switch (value[0]) {
      TacxNeoBikeConstants.OPCODE_FRONT_GEARS => tacxEmulatedFrontTable,
      TacxNeoBikeConstants.OPCODE_REAR_GEARS => tacxEmulatedRearTable,
      _ => null,
    };
    if (table == null) return;
    ble.notify(peripheral.deviceId, TacxNeoBikeConstants.CONTROL_POINT_UUID, [
      TacxControlPointResponse.responseCode,
      value[0],
      TacxControlPointResponse.success,
      table.length,
      ...table,
    ]);
  };
}

/// A Tacx NEO Bike: the FTMS trainer GATT plus the vendor service with the
/// shifters. [withVendorService] false is a bike on old firmware.
FakePeripheral buildTacxNeoBike({
  String deviceId = 'emulated:tacx-neo-bike',
  String name = 'Tacx Neo Bike 12345',
  bool withVendorService = true,
  int features = 0x0087,
}) {
  final peripheral = buildFtmsTrainer(deviceId: deviceId, name: name);
  if (withVendorService) {
    peripheral.services.add(
      BleService(TacxNeoBikeConstants.SERVICE_UUID, [
        bleChar(TacxNeoBikeConstants.FEATURES_UUID, [CharacteristicProperty.read]),
        bleChar(TacxNeoBikeConstants.ERRORS_UUID, [CharacteristicProperty.notify]),
        bleChar(TacxNeoBikeConstants.GEAR_STATUS_UUID, [CharacteristicProperty.notify]),
        bleChar(TacxNeoBikeConstants.BUTTONS_UUID, [CharacteristicProperty.notify]),
        bleChar(TacxNeoBikeConstants.CONTROL_POINT_UUID, [
          CharacteristicProperty.write,
          CharacteristicProperty.indicate,
        ]),
      ]),
    );
    peripheral.readValues[TacxNeoBikeConstants.FEATURES_UUID] = Uint8List.fromList([
      features & 0xff,
      (features >> 8) & 0xff,
    ]);
  }
  return peripheral;
}

final tacxNeoBikeProfile = EmulationProfile(
  name: 'Tacx NEO Bike (trainer + shifters)',
  category: EmulationCategory.controller,
  build: buildTacxNeoBike,
  onRegistered: autoRespondToTacxGearRequests,
  inputs: (session) {
    var front = 1;
    var rear = 5;
    void send() => session.notify(
      TacxNeoBikeConstants.GEAR_STATUS_UUID,
      tacxGearFrame(front: tacxEmulatedFrontTable[front], rear: tacxEmulatedRearTable[rear]),
    );
    EmulatedButton shift(String label, void Function() change) => EmulatedButton(
      label,
      onDown: () {
        change();
        send();
      },
      onUp: () {},
    );
    EmulatedButton button(String label, {required bool left}) => EmulatedButton(
      label,
      onDown: () => session.notify(TacxNeoBikeConstants.BUTTONS_UUID, tacxButtonFrame(left: left, right: !left)),
      onUp: () => session.notify(TacxNeoBikeConstants.BUTTONS_UUID, tacxButtonFrame(left: false, right: false)),
    );
    return [
      shift('Rear harder', () => rear = (rear - 1).clamp(0, tacxEmulatedRearTable.length - 1)),
      shift('Rear easier', () => rear = (rear + 1).clamp(0, tacxEmulatedRearTable.length - 1)),
      shift('Front big', () => front = 1),
      shift('Front small', () => front = 0),
      button('Left button', left: true),
      button('Right button', left: false),
    ];
  },
);

/// A Tacx NEO 2T: the FTMS trainer GATT plus the Tacx Trainer Service with
/// road feel. Logs every road feel command it is given.
FakePeripheral buildTacxNeo2T({String deviceId = 'emulated:tacx-neo-2t', String name = 'Tacx Neo 2T 12345'}) {
  final peripheral = buildFtmsTrainer(deviceId: deviceId, name: name);
  peripheral.services.add(
    BleService(FitnessBikeDefinition.TACX_TRAINER_SERVICE_UUID, [
      bleChar(TacxNeoBikeConstants.FEATURES_UUID, [CharacteristicProperty.read]),
      bleChar(FitnessBikeDefinition.TACX_ROAD_FEEL_UUID, [CharacteristicProperty.write, CharacteristicProperty.indicate]),
    ]),
  );
  peripheral.readValues[TacxNeoBikeConstants.FEATURES_UUID] = Uint8List.fromList([0x41, 0x00]);
  return peripheral;
}

final tacxNeo2TProfile = EmulationProfile(
  name: 'Tacx NEO 2T (trainer with road feel)',
  category: EmulationCategory.accessory,
  build: buildTacxNeo2T,
  onRegistered: (ble, peripheral) {
    peripheral.onWrite = (service, characteristic, value) {
      if (characteristic.toLowerCase() != FitnessBikeDefinition.TACX_ROAD_FEEL_UUID || value.isEmpty) return;
      Logger.info('Emulated NEO 2T: road feel ${value.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
      ble.notify(peripheral.deviceId, FitnessBikeDefinition.TACX_ROAD_FEEL_UUID, [0x20, value[0], 0x01]);
    };
  },
);

/// A steering frame as the Alpine sends it: percent of full lock, right positive.
List<int> tacxAlpineSteeringFrame(double percent) {
  final data = ByteData(3)..setInt16(1, (percent * 10).round(), Endian.little);
  return data.buffer.asUint8List().toList();
}

FakePeripheral buildTacxAlpine({String deviceId = 'emulated:tacx-alpine'}) {
  final peripheral = FakePeripheral(deviceId: deviceId, name: 'Alpine 12345', advertisedServices: const []);
  peripheral.services.addAll([
    BleService(tacxAlpineStatusServiceUuid, [
      bleChar(tacxAlpineSetpointUuid, [CharacteristicProperty.notify]),
      bleChar(tacxAlpineSteeringUuid, [CharacteristicProperty.notify]),
    ]),
    BleService(tacxAlpineSettingsServiceUuid, [
      bleChar(tacxAlpineControlPointUuid, [CharacteristicProperty.write, CharacteristicProperty.indicate]),
    ]),
    ...deviceInfoServices(peripheral),
  ]);
  return peripheral;
}

final tacxAlpineProfile = EmulationProfile(
  name: 'Tacx Alpine',
  category: EmulationCategory.steering,
  build: buildTacxAlpine,
  onRegistered: (ble, peripheral) {
    peripheral.onWrite = (service, characteristic, value) {
      if (characteristic.toLowerCase() != tacxAlpineControlPointUuid || value.isEmpty) return;
      final opcode = value[0];
      ble.notify(peripheral.deviceId, tacxAlpineControlPointUuid, [
        tacxAlpineResponseOpcode,
        opcode,
        kTacxAlpineSuccess,
      ]);
      if (opcode != tacxAlpineSetInclineOpcode || value.length != 4) return;
      final level = ByteData.sublistView(Uint8List.fromList(value)).getInt16(2, Endian.little) ~/ 10;
      ble.notify(peripheral.deviceId, tacxAlpineSetpointUuid, [0x02, 0x02, level & 0xff, (level >> 8) & 0xff]);
    };
  },
  inputs: (session) {
    void steer(double percent) => session.notify(tacxAlpineSteeringUuid, tacxAlpineSteeringFrame(percent));
    return [
      EmulatedAction('Calibrate (center)', run: () {
        for (var i = 0; i < 10; i++) {
          steer(0);
        }
      }),
      EmulatedAction('Steer left', run: () => steer(-35)),
      EmulatedAction('Center', run: () => steer(0)),
      EmulatedAction('Steer right', run: () => steer(35)),
      EmulatedAction('Full right', run: () => steer(100)),
    ];
  },
  decodeWrite: (characteristicUuid, value) {
    if (characteristicUuid != tacxAlpineControlPointUuid) return null;
    if (value.length != 4 || value[0] != tacxAlpineSetInclineOpcode) return null;
    final grade = ByteData.sublistView(Uint8List.fromList(value)).getInt16(2, Endian.little);
    return 'Set incline ${(grade / 100).toStringAsFixed(1)}%';
  },
);
