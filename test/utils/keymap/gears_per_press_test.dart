import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';

KeyPair _pair(InGameAction action, [int? value]) => KeyPair(
  buttons: [ZwiftButtons.shiftUpRight],
  physicalKey: null,
  logicalKey: null,
  inGameAction: action,
  inGameActionValue: value,
);

void main() {
  group('KeyPair.gearsPerPress', () {
    test('a shift without a value moves one gear', () {
      expect(_pair(InGameAction.shiftUp).gearsPerPress, 1);
      expect(_pair(InGameAction.shiftDown).gearsPerPress, 1);
    });

    test('a shift with a value moves that many gears', () {
      expect(_pair(InGameAction.shiftUp, 2).gearsPerPress, 2);
      expect(_pair(InGameAction.shiftDown, 3).gearsPerPress, 3);
    });

    test('is capped to the offered range', () {
      expect(_pair(InGameAction.shiftUp, 99).gearsPerPress, KeyPair.gearsPerPressOptions.last);
      expect(_pair(InGameAction.shiftUp, 0).gearsPerPress, 1);
    });

    test('other actions keep their value for themselves', () {
      expect(_pair(InGameAction.cameraAngle, 3).gearsPerPress, 1);
    });

    test('survives a save and load', () {
      final restored = KeyPair.decode(_pair(InGameAction.shiftUp, 2).encode());
      expect(restored?.gearsPerPress, 2);
    });
  });

  group('BaseActions.pressExtraGears', () {
    test('sends one extra click per extra gear on the press', () async {
      var clicks = 0;
      await BaseActions.pressExtraGears(
        _pair(InGameAction.shiftUp, 3),
        isKeyDown: true,
        click: () async => clicks++,
        gap: Duration.zero,
      );
      expect(clicks, 2);
    });

    test('nothing extra on the release', () async {
      var clicks = 0;
      await BaseActions.pressExtraGears(
        _pair(InGameAction.shiftUp, 3),
        isKeyDown: false,
        click: () async => clicks++,
        gap: Duration.zero,
      );
      expect(clicks, 0);
    });

    test('nothing extra for one gear per press', () async {
      var clicks = 0;
      await BaseActions.pressExtraGears(
        _pair(InGameAction.shiftDown),
        isKeyDown: true,
        click: () async => clicks++,
        gap: Duration.zero,
      );
      expect(clicks, 0);
    });
  });
}
