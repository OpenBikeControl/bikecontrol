import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A controller whose buttons only become known on the first press (SRAM AXS
/// starts with none) showed "Connecting..." under Button Mapping while it was
/// connected — riders read that as a stalled connection.
void main() {
  late AppLocalizations l;

  setUpAll(() async {
    l = await AppLocalizations.load(const Locale('en'));
    core.actionHandler = StubActions();
  });

  test('a connected controller with no known buttons asks for a press, not "Connecting..."', () {
    final device = _NoButtonsDevice()..isConnected = true;

    expect(device.buttonExplanation, isNot(contains('Connecting')));
    expect(device.buttonExplanation, l.pressButtonToAddIt);
  });

  test('the hint is the same whether or not the controller is connected', () {
    final connected = _NoButtonsDevice()..isConnected = true;
    final disconnected = _NoButtonsDevice()..isConnected = false;

    expect(connected.buttonExplanation, disconnected.buttonExplanation);
  });
}

class _NoButtonsDevice extends BaseDevice {
  _NoButtonsDevice() : super('NoButtons', uniqueId: 'no-buttons', availableButtons: [], icon: Icons.gamepad);

  @override
  Future<void> connect() async {}
}
