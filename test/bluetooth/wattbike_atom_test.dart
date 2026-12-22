import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/wattbike/wattbike_atom.dart';
import 'package:bike_control/services/sensors/ble_sensor_source.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/support/intake_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:universal_ble/universal_ble.dart';

/// Records what the decoder hands to the shared press/release handling,
/// instead of running it.
class _RecordingAtom extends WattbikeAtom {
  _RecordingAtom() : super(BleDevice(deviceId: 'atom', name: 'WattbikeAtom12345'));

  final calls = <({List<ControllerButton> buttons, bool longPress})>[];

  @override
  Future<void> handleButtonsClicked(List<ControllerButton>? buttonsClicked, {bool longPress = false}) async {
    calls.add((buttons: List.of(buttonsClicked ?? const []), longPress: longPress));
  }
}

Uint8List frame(int command, List<int> payload, {int seq = 0x42, int model = 0x07}) =>
    Uint8List.fromList([seq, model, command, ...payload, ...List.filled(17 - payload.length, 0)]);

Uint8List button(int button, int action, {int model = 0x07}) => frame(0xC9, [button, action], model: model);

Uint8List gear(int gear, {int model = 0x07}) => frame(0xB6, [gear], model: model);

void main() {
  core.actionHandler = StubActions();
  const notify = WattbikeAtomConstants.NOTIFY_CHARACTERISTIC_UUID;

  group('WattbikeFrame.parse', () {
    test('a button frame names its button and how it was pressed', () {
      final parsed = WattbikeFrame.parse(button(0x01, 0x01)) as WattbikeButtonFrame;
      expect(parsed.button, WattbikeAtomButtons.action);
      expect(parsed.press, WattbikePress.click);

      expect((WattbikeFrame.parse(button(0x02, 0x02)) as WattbikeButtonFrame).button, WattbikeAtomButtons.plus);
      expect((WattbikeFrame.parse(button(0x02, 0x02)) as WattbikeButtonFrame).press, WattbikePress.doubleClick);
      expect((WattbikeFrame.parse(button(0x04, 0x04)) as WattbikeButtonFrame).button, WattbikeAtomButtons.minus);
      expect((WattbikeFrame.parse(button(0x04, 0x04)) as WattbikeButtonFrame).press, WattbikePress.longPress);
    });

    test('a gear frame carries the bike\'s gear', () {
      expect((WattbikeFrame.parse(gear(9)) as WattbikeGearFrame).gear, 9);
    });

    test('the first Atom and the next generation read the same', () {
      expect((WattbikeFrame.parse(gear(7, model: 0x03)) as WattbikeGearFrame).gear, 7);
      expect(
        (WattbikeFrame.parse(button(0x01, 0x01, model: 0x03)) as WattbikeButtonFrame).button,
        WattbikeAtomButtons.action,
      );
    });

    test('other frames and garbage are ignored, never thrown on', () {
      for (final bytes in [
        <int>[],
        [0x42],
        [0x42, 0x07],
        [0x42, 0x07, 0xC9],
        [0x42, 0x07, 0xC9, 0x01],
        [0x42, 0x07, 0xB6],
        [0x42, 0x07, 0xB6, 0x00],
        [0x42, 0x07, 0xC9, 0x08, 0x01],
        [0x42, 0x07, 0xC9, 0x01, 0x08],
        [0xff, 0x03, 0xbf, 0x00, 0x80, 0x30, 0x00, 0xc2, 0x04],
        [0x00, 0x03, 0xc3, 0x04, 0x02, 0xc9, 0x90],
      ]) {
        expect(WattbikeFrame.parse(Uint8List.fromList(bytes)), isNull, reason: '$bytes');
      }
    });
  });

  group('presses', () {
    test('a click is one press and release', () async {
      final atom = _RecordingAtom();
      await atom.processCharacteristic(notify, button(0x02, 0x01));
      expect(atom.calls.map((c) => c.buttons), [
        [WattbikeAtomButtons.plus],
        <ControllerButton>[],
      ]);
      expect(atom.calls.any((c) => c.longPress), isFalse);
    });

    test('the same click twice is two presses', () async {
      final atom = _RecordingAtom();
      await atom.processCharacteristic(notify, button(0x04, 0x01));
      await atom.processCharacteristic(notify, button(0x04, 0x01));
      expect(atom.calls.where((c) => c.buttons.isNotEmpty), hasLength(2));
    });

    test('a double click is two clicks', () async {
      final atom = _RecordingAtom();
      await atom.processCharacteristic(notify, button(0x01, 0x02));
      expect(atom.calls.map((c) => c.buttons), [
        [WattbikeAtomButtons.action],
        <ControllerButton>[],
        [WattbikeAtomButtons.action],
        <ControllerButton>[],
      ]);
    });

    test('a long press is a long press, released right after', () async {
      final atom = _RecordingAtom();
      await atom.processCharacteristic(notify, button(0x01, 0x04));
      expect(atom.calls.map((c) => (c.buttons.map((b) => b.name).join(','), c.longPress)), [
        ('wattbikeAction', true),
        ('', true),
      ]);
    });

    test('gear frames are not presses', () async {
      final atom = _RecordingAtom();
      await atom.processCharacteristic(notify, gear(8));
      expect(atom.calls, isEmpty);
      expect(atom.gear, 8);
    });
  });

  group('detection', () {
    BleDevice scan(String name, {List<String> services = const []}) =>
        BleDevice(deviceId: 'id-$name', name: name, services: services);

    final bikeServices = [
      FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID.toLowerCase(),
      BleSensorSource.cyclingPowerServiceUuid,
    ];

    for (final web in [false, true]) {
      group(web ? 'web' : 'native', () {
        setUp(() => BluetoothDevice.debugIsWeb = () => web);
        tearDown(() => BluetoothDevice.debugIsWeb = null);

        test('an Atom advertising FTMS + CPS is the button host, not a trainer', () {
          final device = BluetoothDevice.fromScanResult(scan('WattbikeAtom12345', services: bikeServices));
          expect(device, isA<WattbikeAtom>());
          expect(device, isNot(isA<ProxyDevice>()));
        });

        test('the name match ignores case and a space', () {
          expect(BluetoothDevice.fromScanResult(scan('WATTBIKEATOM 1')), isA<WattbikeAtom>());
          expect(BluetoothDevice.fromScanResult(scan('Wattbike Atom 1')), isA<WattbikeAtom>());
        });

        test('other Wattbikes are not an Atom', () {
          expect(
            BluetoothDevice.fromScanResult(scan('WattbikeAir1', services: bikeServices)),
            isNot(isA<WattbikeAtom>()),
          );
          expect(BluetoothDevice.fromScanResult(scan('WBProton1', services: bikeServices)), isNot(isA<WattbikeAtom>()));
        });

        test('the Atom is in beta', () {
          expect(BluetoothDevice.fromScanResult(scan('WattbikeAtom12345'))!.isBeta, isTrue);
        });
      });
    }

    test('the support intake knows the bike', () {
      expect(controllerOptionIdFor(WattbikeAtom(scan('WattbikeAtom12345'))), isNotNull);
    });
  });
}
