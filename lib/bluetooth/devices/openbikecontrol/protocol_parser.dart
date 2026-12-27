// OpenBikeControl Protocol Parser (Dart)

// This file is a translation of the Python `protocol_parser.py` example into Dart.
// It provides simple encoding/decoding utilities for the OpenBikeControl message
// types used in the Python example. This is intentionally a small, focused
// module that mirrors the original Python API.

import 'dart:convert';
import 'dart:typed_data';

import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:prop/prop.dart';

class ProtocolParseException implements Exception {
  final String message;
  final Uint8List? raw;
  ProtocolParseException(this.message, [this.raw]);

  @override
  String toString() => 'ProtocolParseException: $message${raw != null ? ' raw=${bytesToReadableHex(raw!)}' : ''}';
}

class OpenBikeProtocolParser {
  // Button ID to name mapping (based on PROTOCOL.md in Python example)
  static const Map<int, ControllerButton> BUTTON_NAMES = {
    // Gear Shifting (0x01-0x0F)
    0x01: ControllerButton('Shift Up', identifier: 0x01, action: InGameAction.shiftUp),
    0x02: ControllerButton('Shift Down', identifier: 0x02, action: InGameAction.shiftDown),
    0x03: ControllerButton('Gear Set', identifier: 0x03, action: InGameAction.gearSet),
    // Navigation (0x10-0x1F)
    0x10: ControllerButton('Up', identifier: 0x10, action: InGameAction.up),
    0x11: ControllerButton('Down', identifier: 0x11, action: InGameAction.down),
    0x12: ControllerButton('Left/Look Left', identifier: 0x12, action: InGameAction.navigateLeft),
    0x13: ControllerButton('Right/Look Right', identifier: 0x13, action: InGameAction.navigateRight),
    0x14: ControllerButton('Select/Confirm', identifier: 0x14, action: InGameAction.select),
    0x15: ControllerButton('Back/Cancel', identifier: 0x15, action: InGameAction.back),
    0x16: ControllerButton('Menu', identifier: 0x16, action: InGameAction.menu),
    0x17: ControllerButton('Home', identifier: 0x17, action: InGameAction.home),
    0x18: ControllerButton('Steer Left', identifier: 0x18, action: InGameAction.steerLeft),
    0x19: ControllerButton('Steer Right', identifier: 0x19, action: InGameAction.steerRight),
    0x1A: ControllerButton('Brake', identifier: 0x1A, action: InGameAction.brake),
    // Social/Emotes (0x20-0x2F)
    0x20: ControllerButton('Emote', identifier: 0x20, action: InGameAction.emote),
    0x21: ControllerButton('Push to Talk', identifier: 0x21, action: InGameAction.pushToTalk),
    // Training Controls (0x30-0x3F)
    0x30: ControllerButton('Increase Difficulty', identifier: 0x30, action: InGameAction.increaseResistance),
    0x31: ControllerButton('Decrease Difficulty', identifier: 0x31, action: InGameAction.decreaseResistance),
    0x32: ControllerButton('Skip Interval', identifier: 0x32, action: InGameAction.skipInterval),
    0x33: ControllerButton('Pause', identifier: 0x33, action: InGameAction.pause),
    0x34: ControllerButton('Resume', identifier: 0x34, action: InGameAction.resume),
    0x35: ControllerButton('Lap', identifier: 0x35, action: InGameAction.lap),
    0x36: ControllerButton('Previous Interval', identifier: 0x36, action: InGameAction.previousInterval),
    0x37: ControllerButton('U-Turn', identifier: 0x37, action: InGameAction.uturn),
    0x38: ControllerButton('Change Mode', identifier: 0x38, action: InGameAction.changeMode),
    0x39: ControllerButton('Take a Break', identifier: 0x39, action: InGameAction.takeBreak),
    0x3A: ControllerButton('Join Rider', identifier: 0x3A, action: InGameAction.joinRider),
    0x3B: ControllerButton('Change Route', identifier: 0x3B, action: InGameAction.changeRoute),
    // View Controls (0x40-0x4F)
    0x40: ControllerButton('Camera View', identifier: 0x40, action: InGameAction.cameraAngle),
    0x41: ControllerButton('Camera 1', identifier: 0x41, action: InGameAction.cameraAngle),
    0x42: ControllerButton('Camera 2', identifier: 0x42, action: InGameAction.cameraAngle),
    0x43: ControllerButton('Camera 3', identifier: 0x43, action: InGameAction.cameraAngle),
    0x44: ControllerButton('HUD Toggle', identifier: 0x44, action: InGameAction.toggleUi),
    0x45: ControllerButton('Map Toggle', identifier: 0x45, action: InGameAction.mapToggle),
    0x46: ControllerButton('Spectate Rider', identifier: 0x46, action: InGameAction.spectateRider),
    // Power-ups (0x50-0x5F)
    0x50: ControllerButton('Power-up 1', identifier: 0x50, action: InGameAction.usePowerUp),
    0x51: ControllerButton('Power-up 2', identifier: 0x51, action: InGameAction.usePowerUp),
    0x52: ControllerButton('Power-up 3', identifier: 0x52, action: InGameAction.usePowerUp),
  };

  // Haptic feedback patterns
  static const Map<String, int> HAPTIC_PATTERNS = {
    'none': 0x00,
    'short': 0x01,
    'double': 0x02,
    'triple': 0x03,
    'long': 0x04,
    'success': 0x05,
    'warning': 0x06,
    'error': 0x07,
  };

  // Message types (for TCP/mDNS protocol)
  static const int MSG_TYPE_BUTTON_STATE = 0x01;
  static const int MSG_TYPE_DEVICE_STATUS = 0x02;
  static const int MSG_TYPE_HAPTIC_FEEDBACK = 0x03;
  static const int MSG_TYPE_APP_INFO = 0x04;

  /// Analog button `0x1B` Steering Angle: the calibrated handlebar angle.
  /// Deliberately NOT in [BUTTON_NAMES] — it is a value, never a press.
  static const int STEERING_ANGLE_BUTTON_ID = 0x1B;

  /// `0x1B` value for "no angle available" (not calibrated, recalibrating,
  /// sensor lost, device gone) — apps fall back to their own steering.
  static const int STEERING_ANGLE_UNAVAILABLE = 0x00;

  /// `0x1B` value for straight ahead.
  static const int STEERING_ANGLE_CENTER = 0x80;

  /// Encodes a calibrated steering angle for `0x1B`: signed 0.5° steps around
  /// [STEERING_ANGLE_CENTER], **positive ⇒ right**, clamped to ±63°
  /// (`0x02`–`0xFE`). Null / non-finite ⇒ [STEERING_ANGLE_UNAVAILABLE]. Never
  /// yields the reserved `0x01` or `0xFF`.
  static int encodeSteeringAngle(double? degreesRight) {
    if (degreesRight == null || !degreesRight.isFinite) return STEERING_ANGLE_UNAVAILABLE;
    return (STEERING_ANGLE_CENTER + (degreesRight * 2).round()).clamp(0x02, 0xFE);
  }

  /// A button-state message carrying only the `0x1B` [value].
  static Uint8List encodeSteeringAngleState(int value) =>
      Uint8List.fromList([MSG_TYPE_BUTTON_STATE, STEERING_ANGLE_BUTTON_ID, value & 0xFF]);

  /// Analog button `0x1C` Look Around: how far the rider's view is turned to
  /// the side, from an analog input such as a paddle. Never steers.
  static const int LOOK_AROUND_BUTTON_ID = 0x1C;

  /// `0x1C` as an app lists it in its App Information. Deliberately NOT in
  /// [BUTTON_NAMES], like `0x1B`: it is a value, never a press, so it is not
  /// part of "every button" (an app that sends an empty list, or none), not a
  /// button of an OpenBikeControl controller, and never sent as pressed.
  static const ControllerButton LOOK_AROUND_BUTTON = ControllerButton(
    'Look Around',
    identifier: LOOK_AROUND_BUTTON_ID,
    action: InGameAction.lookAround,
  );

  /// `0x1C` value for "not looking" (input lost): the app returns the view to
  /// straight ahead.
  static const int LOOK_AROUND_NONE = 0x00;

  /// `0x1C` value for straight ahead; also what a released input sends.
  static const int LOOK_AROUND_CENTER = 0x80;

  /// Encodes a look amount for `0x1C`: [amountRight] from −1 (fully left) to
  /// +1 (fully right) as `0x80 + round(126 × amount)`, clamped to
  /// `0x02`–`0xFE`. Null / non-finite ⇒ [LOOK_AROUND_NONE]. Never yields the
  /// reserved `0x01` or `0xFF`.
  static int encodeLookAround(double? amountRight) {
    if (amountRight == null || !amountRight.isFinite) return LOOK_AROUND_NONE;
    return (LOOK_AROUND_CENTER + (amountRight.clamp(-1.0, 1.0) * 126).round()).clamp(0x02, 0xFE);
  }

  /// A button-state message carrying only the `0x1C` [value].
  static Uint8List encodeLookAroundState(int value) =>
      Uint8List.fromList([MSG_TYPE_BUTTON_STATE, LOOK_AROUND_BUTTON_ID, value & 0xFF]);

  /// Button `0x1A` Brake. A press sends `0x01` (full braking); an analog input
  /// sends its strength instead, see [encodeBrake].
  static const int BRAKE_BUTTON_ID = 0x1A;

  /// `0x1A` value for a released brake.
  static const int BRAKE_RELEASED = 0x00;

  /// Encodes a braking [strength] for `0x1A`: 0 (released) to 1 (one brake
  /// fully applied) as whole percent + 1, so `0x02` (1 %) to `0x65` (100 %).
  /// Below half a percent, null and non-finite are [BRAKE_RELEASED]. Never
  /// yields `0x01`, the digital press.
  static int encodeBrake(double? strength) {
    if (strength == null || !strength.isFinite) return BRAKE_RELEASED;
    final percent = (strength.clamp(0.0, 1.0) * 100).round();
    return percent == 0 ? BRAKE_RELEASED : percent + 1;
  }

  /// A button-state message carrying only the `0x1A` [value].
  static Uint8List encodeBrakeState(int value) =>
      Uint8List.fromList([MSG_TYPE_BUTTON_STATE, BRAKE_BUTTON_ID, value & 0xFF]);

  /// The button an app means by [id] in its App Information: a press from
  /// [BUTTON_NAMES], or the Look Around value. Null for an id that is neither
  /// (`0x1B` Steering Angle and the gear ids are read from
  /// [AppInfo.supportedButtonIds]).
  static ControllerButton? appButton(int id) =>
      BUTTON_NAMES[id] ?? (id == LOOK_AROUND_BUTTON_ID ? LOOK_AROUND_BUTTON : null);

  static const int SHIFT_UP_BUTTON_ID = 0x01;
  static const int SHIFT_DOWN_BUTTON_ID = 0x02;

  /// One digital button press (`pressed`) or its release, on its own.
  static Uint8List encodePress(int buttonId, {required bool pressed}) =>
      Uint8List.fromList([MSG_TYPE_BUTTON_STATE, buttonId, pressed ? 0x01 : 0x00]);

  /// Analog `0x03` Gear Set: a flat, 1-based gear position.
  static const int GEAR_SET_BUTTON_ID = 0x03;

  /// Analog `0x04` Chainring Set: the front ring, 1-based.
  static const int CHAINRING_SET_BUTTON_ID = 0x04;

  /// Analog `0x05` Cassette Set: the rear sprocket, 1-based.
  static const int CASSETTE_SET_BUTTON_ID = 0x05;

  /// A gear position as a gear-selection value: position + 1, so it can't
  /// collide with released (`0x00`) / pressed (`0x01`), capped at `0xFF`.
  static int encodeGearPosition(int position) => (position + 1).clamp(0x02, 0xFF);

  /// A button-state message reporting [position] to [app]: each of Gear Set,
  /// Chainring Set and Cassette Set only if [app] listed that id in its App
  /// Information (an app that predates them may reject unknown ids, and one
  /// that sent an empty list gets none). Null when [app] wants none of them.
  static Uint8List? encodeGearState(ObcGearPosition position, AppInfo app) {
    final ids = app.supportedButtonIds;
    final pairs = <int>[
      if (ids.contains(GEAR_SET_BUTTON_ID)) ...[GEAR_SET_BUTTON_ID, encodeGearPosition(position.flat)],
      if (position.chainring != null && ids.contains(CHAINRING_SET_BUTTON_ID)) ...[
        CHAINRING_SET_BUTTON_ID,
        encodeGearPosition(position.chainring!),
      ],
      if (position.cassette != null && ids.contains(CASSETTE_SET_BUTTON_ID)) ...[
        CASSETTE_SET_BUTTON_ID,
        encodeGearPosition(position.cassette!),
      ],
    ];
    if (pairs.isEmpty) return null;
    return Uint8List.fromList([MSG_TYPE_BUTTON_STATE, ...pairs]);
  }

  /// Parse button state data from binary format.
  /// Data format: [Message_Type, Button_ID_1, State_1, Button_ID_2, State_2, ...]
  static List<ButtonState> parseButtonState(Uint8List data) {
    final buttons = <ButtonState>[];

    if (data.isEmpty) return buttons;

    if (data[0] != MSG_TYPE_BUTTON_STATE) return buttons;

    for (var i = 1; i < data.length; i += 2) {
      if (i + 1 < data.length) {
        final buttonId = data[i];
        final state = data[i + 1];
        // An ID this version doesn't know (0x1B steering angle, a later
        // addition) is skipped: parsers MUST NOT drop the IDs they do know.
        final button = BUTTON_NAMES[buttonId];
        if (button != null) buttons.add(ButtonState(button, state));
      }
    }

    return buttons;
  }

  /// The state a press of [button] sends: an Emote with a chosen [value]
  /// (the Emote menu's 1-6) carries it as value + 1, in the spec's app-specific
  /// emote range (`0x02-0x1F`); every other press is `0x01`.
  static int pressedState(ControllerButton button, int? value) {
    if (button.action == InGameAction.emote && value != null && value >= 1 && value <= 0x1E) {
      return value + 1;
    }
    return 0x01;
  }

  static Uint8List encodeButtonState(List<ButtonState> buttons) {
    final bytes = BytesBuilder();
    bytes.addByte(MSG_TYPE_BUTTON_STATE);
    for (final b in buttons) {
      bytes.addByte(b.button.identifier!);
      bytes.addByte(b.state);
    }
    return bytes.toBytes();
  }

  static DeviceStatus parseDeviceStatus(Uint8List data) {
    if (data.length < 3) {
      throw ProtocolParseException('Device status message too short', data);
    }
    if (data[0] != MSG_TYPE_DEVICE_STATUS) {
      throw ProtocolParseException('Invalid message type: ${data[0]}, expected $MSG_TYPE_DEVICE_STATUS', data);
    }
    final battery = data[1] == 0xFF ? null : data[1];
    final connected = data[2] == 0x01;
    return DeviceStatus(battery: battery, connected: connected);
  }

  static Uint8List encodeDeviceStatus({int? battery, bool connected = true}) {
    final batteryByte = battery == null ? 0xFF : (battery & 0xFF);
    final connectedByte = connected ? 0x01 : 0x00;
    return Uint8List.fromList([MSG_TYPE_DEVICE_STATUS, batteryByte, connectedByte]);
  }

  static Uint8List encodeHapticFeedback({String pattern = 'short', int duration = 0, int intensity = 0}) {
    final patternByte = HAPTIC_PATTERNS[pattern] ?? HAPTIC_PATTERNS['short']!;
    final bytes = Uint8List(4);
    bytes[0] = MSG_TYPE_HAPTIC_FEEDBACK;
    bytes[1] = patternByte;
    bytes[2] = duration & 0xFF;
    bytes[3] = intensity & 0xFF;
    return bytes;
  }

  static HapticFeedbackMessage parseHapticFeedback(Uint8List data) {
    if (data.length < 4) {
      throw ProtocolParseException('Haptic feedback message too short', data);
    }
    if (data[0] != MSG_TYPE_HAPTIC_FEEDBACK) {
      throw ProtocolParseException('Invalid message type: ${data[0]}', data);
    }
    final patternByte = data[1];
    final duration = data[2];
    final intensity = data[3];
    String patternName = 'unknown';
    HAPTIC_PATTERNS.forEach((name, value) {
      if (value == patternByte) patternName = name;
    });

    return HapticFeedbackMessage(
      pattern: patternName,
      patternByte: patternByte,
      duration: duration,
      intensity: intensity,
    );
  }

  static Uint8List encodeAppInfo({
    required String appId,
    required String appVersion,
    required List<ControllerButton> supportedButtons,
  }) {
    final appIdBytes = utf8.encode(appId).take(32).toList();
    final appVersionBytes = utf8.encode(appVersion).take(32).toList();

    final builder = BytesBuilder();
    builder.addByte(MSG_TYPE_APP_INFO);
    builder.addByte(0x01); // Version
    builder.addByte(appIdBytes.length);
    builder.add(appIdBytes);
    builder.addByte(appVersionBytes.length);
    builder.add(appVersionBytes);
    builder.addByte(supportedButtons.length);
    builder.add(supportedButtons.map((e) => e.identifier!).toList());

    return builder.toBytes();
  }

  static AppInfo parseAppInfo(Uint8List data) {
    if (data.isEmpty || data[0] != MSG_TYPE_APP_INFO) {
      throw ProtocolParseException('Invalid message type', data);
    }

    var idx = 1;
    if (data.length < idx + 3) {
      throw ProtocolParseException('App info message too short', data);
    }

    final version = data[idx];
    idx += 1;
    if (version != 0x01) {
      throw ProtocolParseException('Unsupported app info version: $version', data);
    }

    if (idx >= data.length) throw ProtocolParseException('Missing app ID length', data);
    final appIdLen = data[idx];
    idx += 1;
    if (idx + appIdLen > data.length) throw ProtocolParseException('App ID length exceeds buffer', data);
    final appId = utf8.decode(data.sublist(idx, idx + appIdLen));
    idx += appIdLen;

    if (idx >= data.length) throw ProtocolParseException('Missing app version length', data);
    final appVersionLen = data[idx];
    idx += 1;
    if (idx + appVersionLen > data.length) throw ProtocolParseException('App version length exceeds buffer', data);
    final appVersion = utf8.decode(data.sublist(idx, idx + appVersionLen));
    idx += appVersionLen;

    if (idx >= data.length) throw ProtocolParseException('Missing button count', data);
    final buttonCount = data[idx];
    idx += 1;
    if (idx + buttonCount > data.length) throw ProtocolParseException('Button count exceeds buffer', data);
    final buttonIds = data.sublist(idx, idx + buttonCount).toList();

    // BLE.md: "0 indicates the app supports all button types". One button per
    // action, since a press sends every supported button of its action (Camera
    // View, not Camera View + Camera 1-3). The 0x1B steering angle stays
    // opt-in: steering buttons are then sent only as an angle. So does 0x1C
    // Look Around, which only goes to apps that list it.
    final controllerButtons = buttonCount == 0
        ? BUTTON_NAMES.values.distinctBy((b) => b.action).toList()
        : buttonIds.mapNotNull(appButton).toList();

    return AppInfo(
      appId: appId,
      appVersion: appVersion,
      supportedButtonIds: buttonIds,
      supportedButtons: controllerButtons,
      supportedActions: controllerButtons.mapNotNull((b) => b.action).toList(),
    );
  }
}

class AppInfo {
  final String appId;
  final String appVersion;
  final List<ControllerButton> supportedButtons;
  final List<InGameAction> supportedActions;

  /// Every button ID the app listed, including ones that are not presses
  /// (e.g. `0x1B` Steering Angle) and so have no [supportedButtons] entry.
  final List<int> supportedButtonIds;

  AppInfo({
    required this.appId,
    required this.appVersion,
    required this.supportedButtons,
    required this.supportedActions,
    this.supportedButtonIds = const [],
  });

  /// The app steers from `0x1B` Steering Angle, so Steer Left / Right presses
  /// from an angle input may be left out for it.
  bool get supportsSteeringAngle => supportedButtonIds.contains(OpenBikeProtocolParser.STEERING_ANGLE_BUTTON_ID);

  /// The app listed `0x1A` Brake itself, so an analog input may send it a
  /// braking strength instead of a press.
  bool get listsBrake => supportedButtonIds.contains(OpenBikeProtocolParser.BRAKE_BUTTON_ID);

  /// The app listed `0x1C` Look Around, the only apps it is sent to.
  bool get supportsLookAround => supportedButtonIds.contains(OpenBikeProtocolParser.LOOK_AROUND_BUTTON_ID);

  @override
  String toString() =>
      'AppInfo(appId: $appId, appVersion: $appVersion, supportedButtons: $supportedButtons, supportedActions: $supportedActions)';
}

/// The virtual gear BikeControl is in, as OpenBikeControl reports it.
@immutable
class ObcGearPosition {
  const ObcGearPosition({required this.flat, this.chainring, this.cassette});

  /// 1-based gear across the whole drivetrain (`0x03`).
  final int flat;

  /// 1-based front ring (`0x04`); null without front shifting.
  final int? chainring;

  /// 1-based rear sprocket (`0x05`); null without front shifting.
  final int? cassette;

  @override
  bool operator ==(Object other) =>
      other is ObcGearPosition && other.flat == flat && other.chainring == chainring && other.cassette == cassette;

  @override
  int get hashCode => Object.hash(flat, chainring, cassette);

  @override
  String toString() => 'ObcGearPosition(flat: $flat, chainring: $chainring, cassette: $cassette)';
}

/// DeviceStatus message representation
class DeviceStatus {
  final int? battery; // 0-100, null if 0xFF
  final bool connected;

  DeviceStatus({required this.battery, required this.connected});

  @override
  String toString() => 'DeviceStatus(battery: ${battery ?? 'unknown'}, connected: $connected)';
}

class ButtonState {
  /// Represents a single button id/state pair.class ButtonState {
  final ControllerButton button;
  final int state; // 0=released,1=pressed,2-255=analog

  const ButtonState(this.button, this.state);

  @override
  String toString() => formatButtonState(button, state);

  String formatButtonState(ControllerButton button, int state) {
    final buttonName = button.name;

    String stateStr;
    if (state == 0) {
      stateStr = 'RELEASED';
    } else if (state == 1) {
      stateStr = 'PRESSED';
    } else {
      final percentage = ((state - 2) / (255 - 2) * 100).round();
      stateStr = 'ANALOG $percentage%';
    }

    return '$buttonName: $stateStr';
  }
}

/// Haptic feedback representation
class HapticFeedbackMessage {
  final String pattern;
  final int patternByte;
  final int duration; // in 10ms units
  final int intensity; // 0-255

  HapticFeedbackMessage({
    required this.pattern,
    required this.patternByte,
    required this.duration,
    required this.intensity,
  });

  @override
  String toString() => 'HapticFeedback(pattern: $pattern, duration: $duration, intensity: $intensity)';
}
