import 'package:bike_control/bluetooth/devices/elite/elite_square.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';

import '../buttons.dart';
import '../keymap.dart';

/// Panoroad (https://panoroad.cc) — free-roaming indoor cycling on real roads,
/// for macOS, Windows, iOS and Android. Officially supported via the open
/// OpenBikeControl protocol over the network (mDNS). Button events are
/// delivered over the protocol, so there is no keyboard key in its keymap —
/// only which controller button does what by default.
class Panoroad extends SupportedApp {
  @override
  List<(AppConnectionMethod, ConnectionSupport)> get connections => [
    (AppConnectionMethod.obpMdns, ConnectionSupport.supported),
  ];

  /// Drawn from code rather than a bundled file, so the logo also shows in
  /// builds that receive Panoroad through an over-the-air patch.
  @override
  String? get logoSvg => panoroadLogoSvg;

  @override
  String? get officialUrl => 'https://panoroad.cc';

  /// The buttons Panoroad lists in its App Information message, so riders can
  /// map them before Panoroad first connects. It also lists `0x04`, `0x05`
  /// and `0x1B`, which are values BikeControl sends by itself, not actions to
  /// put on a button.
  @override
  List<ControllerButton> get defaultObpSupportedButtons => const [
    0x01, // Shift Up
    0x02, // Shift Down
    0x03, // Gear Set
    0x10, // Up
    0x11, // Down
    0x12, // Left
    0x13, // Right
    0x14, // Select
    0x15, // Back
    0x16, // Menu
    0x18, // Steer Left
    0x19, // Steer Right
    0x1A, // Brake
    0x1C, // Look Around
    0x33, // Pause
    0x34, // Resume
    0x37, // U-Turn
    0x40, // Camera View
    0x44, // HUD Toggle
    0x45, // Map Toggle
  ].map((id) => OpenBikeProtocolParser.appButton(id)!).toList();

  /// Panoroad takes Gear Set as the gear BikeControl reports, not as a press.
  @override
  bool ignoresObpAction(InGameAction action) => action == InGameAction.gearSet;

  Panoroad()
    : super(
        name: 'Panoroad',
        packageName: 'Panoroad',
        officialIntegration: true,
        keymap: Keymap(keyPairs: _defaults()),
      );

  static KeyPair _press(List<ControllerButton> buttons, InGameAction action, {bool hold = false, int? value}) =>
      KeyPair(
        buttons: buttons,
        physicalKey: null,
        logicalKey: null,
        inGameAction: action,
        inGameActionValue: value,
        isLongPress: hold,
      );

  /// Shifting comes first: a button the list doesn't name takes over the
  /// trigger of the first pair holding a button with the same default action.
  static List<KeyPair> _defaults() => [
    // Zwift Play, Ride and Click: the shifters shift, left down and right up.
    _press([ZwiftButtons.shiftUpLeft, ZwiftButtons.shiftDownLeft, ZwiftButtons.sideButtonLeft], InGameAction.shiftDown),
    _press([
      ZwiftButtons.shiftUpRight,
      ZwiftButtons.shiftDownRight,
      ZwiftButtons.sideButtonRight,
    ], InGameAction.shiftUp),
    // The left paddle turns the view: tilted left it looks left, tilted
    // right it looks right, by how far. The right paddle brakes, by how far
    // it is tilted, whichever way.
    _press([ZwiftButtons.paddleLeftInward, ZwiftButtons.paddleLeftOutward], InGameAction.lookAround),
    _press([ZwiftButtons.paddleRightInward, ZwiftButtons.paddleRightOutward], InGameAction.brake, hold: true),
    // Held, the pad steers; in the menu the same presses move left and right.
    _press([ZwiftButtons.navigationLeft], InGameAction.steerLeft, hold: true),
    _press([ZwiftButtons.navigationRight], InGameAction.steerRight, hold: true),
    // Menu rows, and the bike computer's zoom while riding.
    _press([ZwiftButtons.navigationUp], InGameAction.up),
    _press([ZwiftButtons.navigationDown], InGameAction.down),
    _press([ZwiftButtons.navigationDown], InGameAction.uturn, hold: true),
    // Select and Back also flip through the bike computer's pages.
    _press([ZwiftButtons.a], InGameAction.select),
    _press([ZwiftButtons.b], InGameAction.back),
    _press([ZwiftButtons.y], InGameAction.menu),
    // Pause and Resume are two buttons to Panoroad, not a toggle.
    _press([ZwiftButtons.z], InGameAction.pause),
    _press([ZwiftButtons.z], InGameAction.resume, hold: true),
    _press([ZwiftButtons.onOffLeft], InGameAction.mapToggle),
    _press([ZwiftButtons.onOffRight], InGameAction.toggleUi),
    _press([ZwiftButtons.powerUpLeft], InGameAction.uturn),
    _press([ZwiftButtons.powerUpRight], InGameAction.cameraAngle, value: 1),

    // Elite Square: its brake levers brake, the pad and Y/A/B/Z as above.
    // Left and right keep their own Navigate Left / Right.
    _press([EliteSquareButtons.leftBrake, EliteSquareButtons.rightBrake], InGameAction.brake, hold: true),
    _press([EliteSquareButtons.up], InGameAction.up),
    _press([EliteSquareButtons.down], InGameAction.down),
    _press([EliteSquareButtons.a], InGameAction.select),
    _press([EliteSquareButtons.b], InGameAction.back),
    _press([EliteSquareButtons.y], InGameAction.menu),
    _press([EliteSquareButtons.z], InGameAction.pause),
    _press([EliteSquareButtons.z], InGameAction.resume, hold: true),

    // KICKR BIKE: brake levers brake, the steering buttons steer.
    _press([WahooKickrShiftButtons.leftBrake, WahooKickrShiftButtons.rightBrake], InGameAction.brake, hold: true),
    _press([WahooKickrShiftButtons.leftSteer], InGameAction.steerLeft, hold: true),
    _press([WahooKickrShiftButtons.rightSteer], InGameAction.steerRight, hold: true),
  ];
}

/// Panoroad's app icon, the same art as its own app and website.
const panoroadLogoSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
  <rect width="64" height="64" rx="14" fill="#1B2532"/>
  <path fill="#EEF2F6" d="M6 48L22.5 22l4.4 5.5c-2.5 1.3-4.6 3.1-5.8 5.2L12.6 48z"/>
  <path fill="#EEF2F6" d="M41.5 16L58 48H40.6c-0.4-6.4-9.8-8.8-10.2-13.8-0.2-2 1.1-3.9 2.6-5.5z"/>
  <path fill="#E5A55D" d="M24.2 48c2.8-4.4-2.8-7.8-0.6-13.2 1.2-2.9 3.6-4.7 6.5-6l1 1.2c-2.2 1.2-3.9 2.7-4.2 4.7-0.6 5.2 10.6 7.3 10.6 13.3z"/>
</svg>
''';
