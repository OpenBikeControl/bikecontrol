import 'dart:async';
import 'dart:math' as math;

import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/firmware_support.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_haptics.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/services/obc_haptics/obc_haptic_pattern.dart';
import 'package:bike_control/services/obc_haptics/obc_haptics_service.dart';
import 'package:bike_control/services/shift_feedback/shift_feedback_service.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/single_line_exception.dart';
import 'package:bike_control/widgets/zwift_ride_firmware_notice.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Offset;
import 'package:prop/prop.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:url_launcher/url_launcher_string.dart';

abstract class ZwiftDevice extends BluetoothDevice implements HapticTarget {
  ZwiftDevice(super.scanResult, {required super.availableButtons, super.isBeta});

  BleCharacteristic? syncRxCharacteristic;

  List<ControllerButton>? _lastButtonsClicked;

  BleService? customService;

  String? get latestFirmwareVersion;
  List<int> get startCommand => ZwiftConstants.RIDE_ON + ZwiftConstants.RESPONSE_START_CLICK;
  bool get canVibrate => false;

  @override
  Future<void> handleServices(List<BleService> services) async {
    customService =
        services.firstOrNullWhere(
          (service) => service.uuid == ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID.toLowerCase(),
        ) ??
        services.firstOrNullWhere(
          (service) => service.uuid == ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID.toLowerCase(),
        );

    if (customService == null) {
      // A controller running firmware NEWER than the last version we support
      // hides its custom service until the vendor app unlocks it. Telling that
      // rider to update is plainly wrong (their firmware is already the
      // latest), so route them to us instead.
      final beyondSupported = hasFirmwareBeyondSupported;
      actionStreamInternal.add(
        beyondSupported
            ? AlertNotification(
                LogLevel.LOGLEVEL_WARNING,
                AppLocalizations.current.zwiftRideFirmwareNoticeBody(firmwareVersion ?? ''),
                buttonTitle: AppLocalizations.current.onboardingHelpSupport,
                onTap: _openFirmwareSupport,
              )
            : AlertNotification(
                LogLevel.LOGLEVEL_ERROR,
                AppLocalizations.current.firmwareUpdateRequired(name),
                buttonTitle: AppLocalizations.current.zwiftCompanionApp,
                onTap: () => launchUrlString(ZwiftConstants.ZWIFT_COMPANION_URL, mode: LaunchMode.externalApplication),
              ),
      );
      final cause = beyondSupported
          ? 'Firmware $firmwareVersion is newer than the last supported version $latestFirmwareVersion.'
          : 'You may need to update the firmware in Zwift Companion app.';
      throw Exception(
        'Custom service ${[ZwiftConstants.ZWIFT_RIDE_CUSTOM_SERVICE_UUID, ZwiftConstants.ZWIFT_CUSTOM_SERVICE_UUID]} not found for device $this ${device.name ?? device.rawName}.\n$cause\nWe found: ${services.joinToString(transform: (s) => s.uuid)}',
      );
    }

    final asyncCharacteristic = customService!.characteristics.firstOrNullWhere(
      (characteristic) => characteristic.uuid == ZwiftConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID.toLowerCase(),
    );
    final syncTxCharacteristic = customService!.characteristics.firstOrNullWhere(
      (characteristic) => characteristic.uuid == ZwiftConstants.ZWIFT_SYNC_TX_CHARACTERISTIC_UUID.toLowerCase(),
    );
    syncRxCharacteristic = customService!.characteristics.firstOrNullWhere(
      (characteristic) => characteristic.uuid == ZwiftConstants.ZWIFT_SYNC_RX_CHARACTERISTIC_UUID.toLowerCase(),
    );

    if (asyncCharacteristic == null || syncTxCharacteristic == null || syncRxCharacteristic == null) {
      throw Exception('Characteristics not found');
    }

    await UniversalBle.subscribeNotifications(device.deviceId, customService!.uuid, asyncCharacteristic.uuid);
    await UniversalBle.subscribeIndications(device.deviceId, customService!.uuid, syncTxCharacteristic.uuid);

    await setupHandshake();

    announceAvailableFirmwareUpdate();
  }

  /// Controllers (`deviceId|firmware`) already told about newer firmware in
  /// this app session. Kept outside the instance: a reconnect builds a new
  /// device object, and "use both controllers" restarts the left Click V2
  /// about once a minute, which re-raised the same alert every minute. Not
  /// persisted, so an outdated controller is still announced once per launch;
  /// its card keeps showing the update in between.
  static final _announcedFirmwareUpdates = <String>{};

  @visibleForTesting
  static void debugResetFirmwareUpdateAnnouncements() => _announcedFirmwareUpdates.clear();

  /// Tells the rider that newer firmware exists for this controller, once per
  /// controller and firmware version per app session.
  @visibleForTesting
  void announceAvailableFirmwareUpdate() {
    if (!hasNewerFirmwareVersion) return;
    if (!_announcedFirmwareUpdates.add('${device.deviceId}|$firmwareVersion')) return;
    actionStreamInternal.add(
      AlertNotification(
        LogLevel.LOGLEVEL_WARNING,
        AppLocalizations.current.firmwareUpdateAvailable(
          name,
          latestFirmwareVersion!,
          firmwareVersion!,
        ),
        buttonTitle: AppLocalizations.current.zwiftCompanionApp,
        onTap: () => launchUrlString(ZwiftConstants.ZWIFT_COMPANION_URL, mode: LaunchMode.externalApplication),
      ),
    );
  }

  /// True when [latestFirmwareVersion] is strictly newer than the firmware we
  /// read off the device. Uses the same lenient parser as
  /// [hasFirmwareBeyondSupported], so a four-component version like `1.2.0.24`
  /// is compared on its leading `major.minor.patch` instead of being discarded.
  /// Fail safe: missing or unparseable input returns false — we never prompt an
  /// update we cannot justify.
  bool get hasNewerFirmwareVersion {
    final installed = parseLenientFirmwareVersion(firmwareVersion);
    final latest = parseLenientFirmwareVersion(latestFirmwareVersion);
    if (installed == null || latest == null) return false;
    return installed < latest;
  }

  /// Opens the in-app support chat for a controller whose firmware is past the
  /// last version we support. Runs from the alert's button, i.e. outside any
  /// widget, so it borrows the root navigator context and stays silent when
  /// there is none (headless/tests).
  void _openFirmwareSupport() {
    final context = navigatorKey.currentContext;
    if (context == null) return;
    openZwiftRideFirmwareSupport(context, this);
  }

  /// True when the connected firmware is newer than [latestFirmwareVersion],
  /// the last version we support. For a Zwift Ride that means >1.2.0 — the
  /// server-locked firmware that stops it working with third-party apps.
  /// Fail safe: unparseable or missing versions return false.
  bool get hasFirmwareBeyondSupported => isFirmwareBeyondSupported(firmwareVersion, latestFirmwareVersion);

  Future<void> setupHandshake() async {
    await UniversalBle.write(
      device.deviceId,
      customService!.uuid,
      syncRxCharacteristic!.uuid,
      ZwiftConstants.RIDE_ON,
      withoutResponse: true,
    );
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (bytes.isEmpty) {
      return;
    }

    try {
      if (bytes.startsWith(startCommand)) {
        processDevicePublicKeyResponse(bytes);
      } else {
        processData(bytes);
      }
    } catch (e, stackTrace) {
      print("Error processing data: $e");
      print("Stack Trace: $stackTrace");
      if (e is SingleLineException) {
        actionStreamInternal.add(LogNotification(e.message));
      } else {
        actionStreamInternal.add(LogNotification("$e\n$stackTrace"));
      }
    }
  }

  void processDevicePublicKeyResponse(Uint8List bytes) {
    final devicePublicKeyBytes = bytes.sublist(
      ZwiftConstants.RIDE_ON.length + ZwiftConstants.RESPONSE_START_CLICK.length,
    );
    if (kDebugMode) {
      print("Device Public Key - ${devicePublicKeyBytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
    }
  }

  Future<void> processData(Uint8List bytes) async {
    int type = bytes[0];
    Uint8List message = bytes.sublist(1);

    switch (type) {
      case ZwiftConstants.EMPTY_MESSAGE_TYPE:
        //print("Empty Message"); // expected when nothing happening
        break;
      case ZwiftConstants.BATTERY_LEVEL_TYPE:
        if (batteryLevel != message[1]) {
          batteryLevel = message[1];
          core.connection.signalChange(this);
        }
        break;
      case ZwiftConstants.CLICK_NOTIFICATION_MESSAGE_TYPE:
      case ZwiftConstants.PLAY_NOTIFICATION_MESSAGE_TYPE:
      case ZwiftConstants.RIDE_NOTIFICATION_MESSAGE_TYPE:
        try {
          handleClickNotification(message);
        } catch (e) {
          actionStreamInternal.add(LogNotification(e.toString()));
        }
        break;
    }
  }

  /// Acts on a keypad notification: the buttons it presses, and how far the
  /// paddles assigned to Look Around or Brake are tilted.
  @protected
  void handleClickNotification(Uint8List message) {
    _paddleLeft = 0;
    _paddleRight = 0;
    final buttonsClicked = processClickNotification(message);
    handleButtonsClicked(_takeAnalog(buttonsClicked));
  }

  /// Signed analog values of the paddles in the notification being parsed; a
  /// paddle it doesn't mention is at rest.
  int _paddleLeft = 0;
  int _paddleRight = 0;

  /// Whether this device's travel is with the Look Around broadcaster.
  bool _lookReported = false;

  /// Whether this device's travel is with the Brake broadcaster.
  bool _brakeReported = false;

  late final List<ControllerButton> _paddleButtons = availableButtons.where(ZwiftPaddle.isPaddle).toList();

  /// Notes the signed analog [value] of the [right] (or left) paddle while a
  /// notification is parsed: the raw travel, before any press threshold.
  @protected
  void paddleTravel({required bool right, required int value}) {
    if (right) {
      _paddleRight = value;
    } else {
      _paddleLeft = value;
    }
  }

  /// A paddle direction assigned to an analog action is read as travel only:
  /// its travel goes to that action's broadcaster and its button leaves
  /// [buttonsClicked], so it presses nothing.
  ///
  /// - Look Around: the paddle's signed travel, tilted left negative and
  ///   right positive. One paddle with both directions assigned looks both
  ///   ways; with one direction assigned only that side looks. Paddles add up.
  /// - Brake: how far the paddle is tilted, whichever of its assigned
  ///   directions, as a braking strength. Only while a connected app takes
  ///   the strength; otherwise Brake stays the press it is for every other
  ///   app, with the press threshold.
  ///
  /// Every other assignment is left as it was.
  List<ControllerButton> _takeAnalog(List<ControllerButton> buttonsClicked) {
    final looks = _paddleButtons.any(isAssignedToLookAround);
    final brakes = core.obcBrake.reachesAnApp && _paddleButtons.any(_isAssignedToBrake);
    if (!looks) _stopLookAround();
    if (!brakes) _stopBrake();
    if (!looks && !brakes) return buttonsClicked;

    final analog = <ControllerButton>{};
    var look = 0.0;
    var brake = 0.0;
    for (final (right, value) in [(false, _paddleLeft), (true, _paddleRight)]) {
      if (value == 0) continue;
      final button = ZwiftPaddle.button(right: right, value: value);
      if (looks && isAssignedToLookAround(button)) {
        analog.add(button);
        look += ZwiftPaddle.signedTravel(value);
      } else if (brakes && _isAssignedToBrake(button)) {
        analog.add(button);
        brake = math.max(brake, ZwiftPaddle.travel(value));
      }
    }
    if (looks) {
      _lookReported = true;
      core.obcLookAround.setLook(this, look);
    }
    if (brakes) {
      _brakeReported = true;
      core.obcBrake.setBrake(this, brake);
    }
    return analog.isEmpty ? buttonsClicked : buttonsClicked.where((b) => !analog.contains(b)).toList();
  }

  static bool _isAssignedToBrake(ControllerButton button) => isAssignedTo(button, InGameAction.brake);

  void _stopLookAround() {
    if (!_lookReported) return;
    _lookReported = false;
    core.obcLookAround.remove(this);
  }

  void _stopBrake() {
    if (!_brakeReported) return;
    _brakeReported = false;
    core.obcBrake.remove(this);
  }

  @override
  Future<void> disconnect() async {
    _stopLookAround();
    _stopBrake();
    await super.disconnect();
  }

  @override
  Future<void> handleButtonsClicked(List<ControllerButton>? buttonsClicked, {bool longPress = false}) async {
    // the same messages are sent multiple times, so ignore
    if (_lastButtonsClicked == null || _lastButtonsClicked?.contentEquals(buttonsClicked ?? []) == false) {
      super.handleButtonsClicked(buttonsClicked, longPress: longPress);
    }
    _lastButtonsClicked = buttonsClicked;
  }

  List<ControllerButton> processClickNotification(Uint8List message);

  /// How a gear change feels; what Zwift itself sends.
  List<int> get shiftHapticWave => ZwiftHaptics.playShiftWave;

  /// The side a shift is felt on.
  ZwiftHapticSide shiftHapticSide({required bool up}) => ZwiftHapticSide.both;

  /// Vibrates once the press has changed the gear, or found no gear left:
  /// never ahead of the shift, so a press that shifts nothing stays still.
  @override
  void onActionPerformed(ControllerButton button, ButtonTrigger trigger, ActionResult result) {
    if (!canVibrate || customService == null || syncRxCharacteristic == null) return;
    if (!core.settings.getVibrationEnabled()) return;

    final action = _shiftAction(button, trigger);
    final delivered = result is Success ? action : null;
    final cue =
        result.shiftCue ??
        switch (delivered) {
          InGameAction.shiftUp => ShiftCue.up,
          InGameAction.shiftDown => ShiftCue.down,
          _ => null,
        };
    final command = switch (cue) {
      ShiftCue.up => ZwiftHaptics.wave(shiftHapticWave, side: shiftHapticSide(up: true)),
      ShiftCue.down => ZwiftHaptics.wave(shiftHapticWave, side: shiftHapticSide(up: false)),
      ShiftCue.limit => ZwiftHaptics.pattern(
        ZwiftHaptics.limitPattern,
        side: shiftHapticSide(up: action != InGameAction.shiftDown),
      ),
      _ => null,
    };
    if (command == null) return;
    // Not awaited: the buzz must never hold up the next press.
    unawaited(
      _writeHaptic(command).catchError((Object e, StackTrace s) => recordError(e, s, context: 'ZwiftDevice.haptic')),
    );
  }

  /// The mapped action, or for a button mapped to a bare key the one it has by
  /// default, so shifting with keyboard shortcuts is felt too.
  InGameAction? _shiftAction(ControllerButton button, ButtonTrigger trigger) {
    final keyPair = core.actionHandler.supportedApp?.keymap.getKeyPair(button, trigger: trigger);
    if (keyPair == null) return null;
    if (keyPair.inGameAction != null) return keyPair.inGameAction;
    final isKeyOrTouch = (keyPair.physicalKey != null && !keyPair.isSpecialKey) || keyPair.touchPosition != Offset.zero;
    return isKeyOrTouch ? button.action : null;
  }

  /// Haptics an OpenBikeControl app asked for. The controller's buzz has a
  /// fixed length and strength, so each pulse is one buzz.
  @override
  Future<void> playPulses(List<HapticPulse> pulses) async {
    if (!canVibrate || customService == null || syncRxCharacteristic == null) return;
    for (final pulse in pulses) {
      await _writeHaptic(ZwiftHaptics.pattern(ZwiftHaptics.limitPattern));
      await Future<void>.delayed(pulse.on + pulse.off);
    }
  }

  @override
  Future<void> stopHaptics() async {}

  Future<void> _writeHaptic(Uint8List command) async {
    await UniversalBle.write(
      device.deviceId,
      customService!.uuid,
      syncRxCharacteristic!.uuid,
      command,
      withoutResponse: true,
    );
  }

  // Vibration on shift is a row of the controller page's actions (above
  // Reset to defaults), not a loose preference: see ControllerSettingsPage.
}
