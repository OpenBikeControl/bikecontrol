import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/services/obc_haptics/obc_haptic_pattern.dart';
import 'package:bike_control/services/obc_haptics/obc_haptics_service.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:dartx/dartx.dart';
import 'package:gamepads/gamepads.dart';
import 'package:gamepads_platform_interface/gamepads_platform_interface.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

class GamepadDevice extends BaseDevice implements HapticTarget {
  final String id;

  GamepadDevice(super.name, {required this.id}) : super(availableButtons: [], uniqueId: id, icon: LucideIcons.gamepad2);

  List<ControllerButton> _lastButtonsClicked = [];

  bool _canRumble = false;

  /// Whether the pad has rumble motors, known shortly after [connect].
  bool get canRumble => _canRumble;

  @override
  Future<void> connect() async {
    isConnected = true;
    unawaited(_detectRumble());

    await _cancelEventSubscriptions();
    _normalizedSubscription = Gamepads.normalizedEvents.where((pad) => pad.gamepadId == id).listen((event) {
      _handleEvent(event.button?.name ?? event.axis!.name, isAxis: event.axis != null, value: event.value);
    });

    // Generic controllers (no gamepad mapping, e.g. DirectInput pads on Windows) send raw keys like
    // "button-3" or "axis-1" that normalization drops.
    _rawSubscription = Gamepads.events
        .where((event) => event.gamepadId == id && _rawKeyPattern.hasMatch(event.key))
        .listen((event) => _handleEvent(event.key, isAxis: event.type == KeyType.analog, value: event.value));
  }

  StreamSubscription<NormalizedGamepadEvent>? _normalizedSubscription;
  StreamSubscription<GamepadEvent>? _rawSubscription;

  /// Stops this pad's input: a disconnected or forgotten pad must not keep
  /// firing actions.
  @override
  Future<void> disconnect() async {
    await _cancelEventSubscriptions();
    _lookByAxis.clear();
    _brakeByAxis.clear();
    _reportAnalog();
    await super.disconnect();
  }

  /// The stick and trigger axes, by their normalized names.
  static final _analogAxes = {for (final axis in GamepadAxis.values) axis.name};

  /// Whether [button] is one direction of a stick or trigger (`leftStickX_-1`,
  /// `rightTrigger_1`): an input with travel, which Look Around and Brake can
  /// read as a value instead of a press.
  static bool isAnalogAxisButton(ControllerButton button) {
    final i = button.name.lastIndexOf('_');
    if (i <= 0) return false;
    final direction = button.name.substring(i + 1);
    return (direction == '1' || direction == '-1') && _analogAxes.contains(button.name.substring(0, i));
  }

  /// Travel below this counts as at rest, so a stick that drifts a little
  /// doesn't keep looking or braking.
  static const analogDeadZone = 0.1;

  /// Signed travel of each axis direction assigned to Look Around, and the
  /// strength of each assigned to Brake, by axis name.
  final Map<String, double> _lookByAxis = {};
  final Map<String, double> _brakeByAxis = {};
  bool _lookReported = false;
  bool _brakeReported = false;

  bool _assigned(String buttonName, InGameAction action) {
    final keymap = core.actionHandler.supportedApp?.keymap;
    if (keymap == null) return false;
    return keymap.keyPairs.any((kp) => kp.inGameAction == action && kp.buttons.any((b) => b.name == buttonName));
  }

  /// Reads a stick or trigger direction assigned to Look Around or Brake as
  /// travel, like a Zwift paddle: its value goes to that action's broadcaster
  /// and it presses nothing. Brake only while a connected app takes the
  /// strength; otherwise it stays a press. Returns whether the event was
  /// used up here.
  bool _takeAnalog(String axis, double value) {
    if (!_analogAxes.contains(axis)) return false;
    final up = '${axis}_1';
    final down = '${axis}_-1';
    final looks = _assigned(up, InGameAction.lookAround) || _assigned(down, InGameAction.lookAround);
    final brakes =
        core.obcBrake.reachesAnApp && (_assigned(up, InGameAction.brake) || _assigned(down, InGameAction.brake));
    if (!looks) _lookByAxis.remove(axis);
    if (!brakes) _brakeByAxis.remove(axis);
    if (!looks && !brakes) {
      _reportAnalog();
      return false;
    }

    final travel = value.abs() < analogDeadZone ? 0.0 : value.clamp(-1.0, 1.0);
    final direction = value < 0 ? down : up;
    final looksHere = looks && _assigned(direction, InGameAction.lookAround);
    final brakesHere = brakes && _assigned(direction, InGameAction.brake);
    if (looks) _lookByAxis[axis] = looksHere ? travel : 0.0;
    if (brakes) _brakeByAxis[axis] = brakesHere ? travel.abs() : 0.0;
    _reportAnalog();

    // Back at rest a press of the other direction may still be held: let the
    // normal path release it.
    if (travel == 0 && _lastButtonsClicked.isNotEmpty) return false;
    return looksHere || brakesHere;
  }

  void _reportAnalog() {
    if (_lookByAxis.isNotEmpty) {
      _lookReported = true;
      core.obcLookAround.setLook(this, lookAmount(_lookByAxis.values));
    } else if (_lookReported) {
      _lookReported = false;
      core.obcLookAround.remove(this);
    }
    if (_brakeByAxis.isNotEmpty) {
      _brakeReported = true;
      core.obcBrake.setBrake(this, _brakeByAxis.values.fold(0.0, math.max));
    } else if (_brakeReported) {
      _brakeReported = false;
      core.obcBrake.remove(this);
    }
  }

  Future<void> _cancelEventSubscriptions() async {
    final normalized = _normalizedSubscription;
    final raw = _rawSubscription;
    _normalizedSubscription = null;
    _rawSubscription = null;
    await normalized?.cancel();
    await raw?.cancel();
  }

  static final _rawKeyPattern = RegExp(r'^(button-|axis-|switch\d+-)');

  Future<void> _detectRumble() async {
    try {
      _canRumble = await GamepadsPlatformInterface.instance.hasRumble(id);
    } catch (e) {
      Logger.warn('Gamepad rumble check failed: $e');
    }
    if (_canRumble) core.connection.signalChange(this);
  }

  /// A short buzz for a shift, like the phone's: firmer up than down, and two
  /// strong pulses when there is no next gear.
  Future<void> playShiftCue(ShiftCue cue) async {
    if (!_canRumble) return;
    final platform = GamepadsPlatformInterface.instance;
    switch (cue) {
      case ShiftCue.up:
        await platform.rumble(id, lowFrequency: 0.3, highFrequency: 0.6, duration: const Duration(milliseconds: 80));
      case ShiftCue.down:
        await platform.rumble(id, lowFrequency: 0.15, highFrequency: 0.4, duration: const Duration(milliseconds: 60));
      case ShiftCue.limit:
        const pulse = Duration(milliseconds: 90);
        await platform.rumble(id, lowFrequency: 0.7, highFrequency: 0.7, duration: pulse);
        await Future<void>.delayed(pulse + const Duration(milliseconds: 80));
        await platform.rumble(id, lowFrequency: 0.7, highFrequency: 0.7, duration: pulse);
      case ShiftCue.zoneIn || ShiftCue.zoneOut:
        // Not a shift: the controller in the rider's hand stays still.
        return;
    }
  }

  /// Haptics an OpenBikeControl app asked for.
  @override
  Future<void> playPulses(List<HapticPulse> pulses) async {
    if (!_canRumble) return;
    final platform = GamepadsPlatformInterface.instance;
    for (final pulse in pulses) {
      await platform.rumble(id, lowFrequency: pulse.intensity, highFrequency: pulse.intensity, duration: pulse.on);
      await Future<void>.delayed(pulse.on + pulse.off);
    }
  }

  @override
  Future<void> stopHaptics() async {
    if (_canRumble) await GamepadsPlatformInterface.instance.stopRumble(id);
  }

  /// Android key names of the gamepad buttons, by normalized button name.
  static const androidKeyCodes = {
    'a': 'KEYCODE_BUTTON_A',
    'b': 'KEYCODE_BUTTON_B',
    'x': 'KEYCODE_BUTTON_X',
    'y': 'KEYCODE_BUTTON_Y',
    'leftBumper': 'KEYCODE_BUTTON_L1',
    'rightBumper': 'KEYCODE_BUTTON_R1',
    'leftTrigger': 'KEYCODE_BUTTON_L2',
    'rightTrigger': 'KEYCODE_BUTTON_R2',
    'back': 'KEYCODE_BUTTON_SELECT',
    'start': 'KEYCODE_BUTTON_START',
    'home': 'KEYCODE_BUTTON_MODE',
    'leftStick': 'KEYCODE_BUTTON_THUMBL',
    'rightStick': 'KEYCODE_BUTTON_THUMBR',
    'dpadUp': 'KEYCODE_DPAD_UP',
    'dpadDown': 'KEYCODE_DPAD_DOWN',
    'dpadLeft': 'KEYCODE_DPAD_LEFT',
    'dpadRight': 'KEYCODE_DPAD_RIGHT',
  };

  static final _androidNormalizer = GamepadNormalizer.forPlatform(GamepadPlatform.android);

  /// Android: a button press the accessibility service caught. Gamepad input
  /// only reaches the activity while BikeControl is in front; behind the
  /// trainer app, the service is the only way in (buttons only, no sticks).
  ///
  /// Returns false for a key that is no gamepad button (volume, media, enter,
  /// letters...): a HID keyboard or remote Android also lists as a gamepad
  /// sends those, and they belong to the HID keyboard path.
  bool handleAccessibilityKey(String key, {required bool keyDown}) {
    final value = keyDown ? 1.0 : 0.0;
    final events = _androidNormalizer
        .normalize(GamepadEvent(gamepadId: id, timestamp: 0, type: KeyType.button, key: key, value: value))
        .where((event) => event.button != null)
        .toList();
    for (final event in events) {
      _handleEvent(event.button!.name, isAxis: false, value: event.value);
    }
    return events.isNotEmpty;
  }

  /// Test seam: a normalized stick or trigger moving to [value].
  @visibleForTesting
  void debugAxis(String axis, double value) => _handleEvent(axis, isAxis: true, value: value);

  void _handleEvent(String name, {required bool isAxis, required double value}) {
    if (isAxis && _takeAnalog(name, value)) return;
    if (isAxis && value.abs().round() != 1 && value.abs().round() != 0) {
      // ignore axis events that are not fully pressed to avoid accidental triggers from analog drift or light touches
      return;
    }
    final buttonKey = isAxis ? '${name}_${value.round()}' : name;

    actionStreamInternal.add(
      LogNotification('Gamepad event: $name value $value'),
    );

    if (isAxis) {
      if (value.round().abs() != 0) {
        ControllerButton button = getOrAddButton(
          buttonKey,
          () => ControllerButton(buttonKey, sourceDeviceId: id),
        );
        final buttonsClicked = [button];
        if (_lastButtonsClicked.contentEquals(buttonsClicked) == false) {
          handleButtonsClicked(buttonsClicked);
        }
        _lastButtonsClicked = buttonsClicked;
      } else {
        _lastButtonsClicked = [];
        handleButtonsClicked([]);
      }
    } else {
      ControllerButton button = getOrAddButton(
        buttonKey,
        () => ControllerButton(buttonKey, sourceDeviceId: id),
      );
      final buttonsClicked = value.toInt() == 1 ? [button] : <ControllerButton>[];
      if (_lastButtonsClicked.contentEquals(buttonsClicked) == false) {
        Logger.info("Buttons clicked: ${buttonsClicked.map((b) => b.name).join(', ')}");
        handleButtonsClicked(buttonsClicked);
      }
      _lastButtonsClicked = buttonsClicked;
    }
  }

  /// Android only delivers gamepad input to the app in front; behind the
  /// trainer app, BikeControl only gets the buttons through its accessibility
  /// service. Without it the gamepad works only while BikeControl is open.
  bool get _needsAccessibility => core.androidHidKeys.needsAccessibility;

  @override
  DeviceSetupNeed? get setupNeed => _needsAccessibility ? DeviceSetupNeed.setup : null;

  /// One accessibility service covers every gamepad.
  @override
  String get setupPromptKey => 'android-accessibility';

  @override
  Future<void> openSetup(BuildContext context) async {
    if (!_needsAccessibility) return;
    await AccessibilityRequirement().call(context, () {});
    await core.androidHidKeys.refreshAccessibilityEnabled();
  }

  @override
  List<Widget> showAdditionalInformation(BuildContext context) {
    return [
      if (Platform.isAndroid && _needsAccessibility)
        Warning(
          children: [
            Text(context.i18n.androidAccessibilityHint).xSmall,
          ],
        ),
    ];
  }
}
