import 'dart:async';

import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/steering_device.dart';
import 'package:bike_control/bluetooth/devices/tacx/tacx_alpine_protocol.dart';
import 'package:bike_control/bluetooth/incline/manual_incline_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/widgets/controller/controller_layout.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:universal_ble/universal_ble.dart';

/// The Alpine reports percent of full lock, the app steers in degrees. The
/// angle at full lock is not documented; 45° is an assumption that puts the
/// default 10° dead zone at about a fifth of the way.
const double _fullLockDegrees = 45.0;

const double _steerThreshold = 10.0;
const double _levelDegreeStep = 10.0;
const int _maxLevels = 5;
const int _calibrationSampleCount = 10;
const Duration _keyRepeat = Duration(milliseconds: 40);

/// The Alpine now and then sends a single full-lock sample while the bars are
/// straight. A jump this large (percent) has to be confirmed first: by the
/// next sample, or by no other sample arriving within [_jumpConfirm].
const double _jumpPercent = 40.0;
const Duration _jumpConfirm = Duration(milliseconds: 200);

/// How long an incline write waits for the Alpine's reply.
const Duration _ackTimeout = Duration(seconds: 1);

class TacxAlpineButtons {
  static final ControllerButton leftSteer = ControllerButton('leftSteer', action: InGameAction.steerLeft);
  static final ControllerButton rightSteer = ControllerButton('rightSteer', action: InGameAction.steerRight);
  static List<ControllerButton> get values => [leftSteer, rightSteer];
}

/// Garmin Tacx Alpine: steering, and incline driven by the bridge's grade (via
/// [ManualInclineDevice]). The first incline puts the Alpine in manual mode, so a
/// linked trainer no longer drives it; its AUTO button hands it back.
class TacxAlpine extends BluetoothDevice
    with Accessory, ManualInclineDevice
    implements SteeringDevice, RecalibratableSteering, AdjustableDeadZone {
  TacxAlpine(super.scanResult) : super(availableButtons: TacxAlpineButtons.values, isBeta: true);

  @visibleForTesting
  Future<void> Function(Uint8List bytes)? debugWriteSink;

  Completer<int?>? _pendingAck;
  bool _hasControlPoint = false;

  @override
  ControllerLayout get controllerLayout => ControllerLayout(
    aspectRatio: 2.4,
    shape: ContourShape.steeringPad,
    positions: {
      TacxAlpineButtons.leftSteer: const Offset(0.2, 0.5),
      TacxAlpineButtons.rightSteer: const Offset(0.8, 0.5),
    },
  );

  final List<double> _calibrationSamples = [];
  double _center = 0.0;
  double? _lastPercent;
  double? _heldJump;
  Timer? _jumpTimer;
  int? _lastRoundedAngle;
  bool _isProcessingKeypresses = false;
  int _keypressGeneration = 0;

  @override
  final ValueNotifier<double> steeringAngle = ValueNotifier(0.0);
  final ValueNotifier<bool> steeringCalibratedN = ValueNotifier(false);

  @override
  ValueListenable<bool> get steeringCalibrated => steeringCalibratedN;
  @override
  double get steeringThreshold => core.settings.getSteeringThreshold('alpine', _steerThreshold);
  @override
  List<int> get deadZoneChoices => [for (var v = 3; v <= 20; v++) v];
  @override
  void setSteeringThreshold(int degrees) => core.settings.setSteeringThreshold('alpine', degrees);
  @override
  ControllerButton get steerLeftButton => TacxAlpineButtons.leftSteer;
  @override
  ControllerButton get steerRightButton => TacxAlpineButtons.rightSteer;

  @override
  void recalibrate() {
    _clearJump();
    _lastPercent = null;
    _keypressGeneration++;
    _isProcessingKeypresses = false;
    _calibrationSamples.clear();
    _center = 0.0;
    steeringCalibratedN.value = false;
    steeringAngle.value = 0.0;
    _lastRoundedAngle = null;
    unawaited(handleButtonsClicked([]));
  }

  @override
  Future<void> handleServices(List<BleService> services) async {
    _clearJump();
    _lastPercent = null;
    _hasControlPoint = false;
    final steering = _find(services, tacxAlpineStatusServiceUuid, tacxAlpineSteeringUuid);
    if (steering == null) throw Exception('Tacx Alpine steering characteristic not found');
    await UniversalBle.subscribeNotifications(device.deviceId, tacxAlpineStatusServiceUuid, steering.uuid);

    if (_find(services, tacxAlpineSettingsServiceUuid, tacxAlpineControlPointUuid) == null) return;
    try {
      await UniversalBle.subscribeNotifications(device.deviceId, tacxAlpineStatusServiceUuid, tacxAlpineSetpointUuid);
      await UniversalBle.subscribeIndications(
        device.deviceId,
        tacxAlpineSettingsServiceUuid,
        tacxAlpineControlPointUuid,
      );
      _hasControlPoint = true;
    } catch (e, s) {
      recordError(e, s, context: 'TacxAlpine: incline setup failed');
    }
  }

  BleCharacteristic? _find(List<BleService> services, String service, String characteristic) => services
      .firstOrNullWhere((s) => s.uuid.toLowerCase() == service)
      ?.characteristics
      .firstOrNullWhere((c) => c.uuid.toLowerCase() == characteristic);

  Future<void> _send(Uint8List bytes) => UniversalBle.write(
    device.deviceId,
    tacxAlpineSettingsServiceUuid,
    tacxAlpineControlPointUuid,
    bytes,
    withoutResponse: false,
  );

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    switch (characteristic.toLowerCase()) {
      case tacxAlpineSteeringUuid:
        final percent = tacxAlpineSteeringPercent(bytes);
        if (percent != null) _filterJumps(percent);
      case tacxAlpineSetpointUuid:
        final reported = tacxAlpineReportedIncline001(bytes);
        if (reported != null) inclineReported.value = reported;
      case tacxAlpineControlPointUuid:
        final code = tacxAlpineResult(bytes, tacxAlpineSetInclineOpcode);
        if (code == null) return;
        final pending = _pendingAck;
        _pendingAck = null;
        if (pending != null && !pending.isCompleted) pending.complete(code);
    }
  }

  void _clearJump() {
    _jumpTimer?.cancel();
    _jumpTimer = null;
    _heldJump = null;
  }

  void _filterJumps(double percent) {
    final last = _lastPercent;
    final held = _heldJump;
    _clearJump();
    final jumped = last != null && (percent - last).abs() >= _jumpPercent;
    final confirmed = held != null && (percent - held).abs() < _jumpPercent;
    if (jumped && !confirmed) {
      _heldJump = percent;
      _jumpTimer = Timer(_jumpConfirm, () {
        _clearJump();
        _handleSteering(percent);
      });
      return;
    }
    _handleSteering(percent);
  }

  void _handleSteering(double percent) {
    _lastPercent = percent;
    if (!steeringCalibratedN.value) {
      _calibrationSamples.add(percent);
      if (_calibrationSamples.length >= _calibrationSampleCount) {
        // Median: a stray first sample must not shift the center.
        _center = (_calibrationSamples..sort())[_calibrationSampleCount ~/ 2];
        steeringCalibratedN.value = true;
      }
      return;
    }
    final angle = (percent - _center) * _fullLockDegrees / 100;
    // Gauge convention is positive ⇒ left; the Alpine's positive steers right.
    steeringAngle.value = -angle;
    final rounded = angle.round();
    if (_lastRoundedAngle == rounded) return;
    _lastRoundedAngle = rounded;
    if (rounded.abs() <= steeringThreshold) {
      // Presses still pending would hold the button down again.
      _keypressGeneration++;
      _isProcessingKeypresses = false;
      unawaited(handleButtonsClicked([]));
      return;
    }
    final levels = (rounded.abs() / _levelDegreeStep).floor().clamp(1, _maxLevels);
    unawaited(_repeatKeypresses(rounded > 0 ? TacxAlpineButtons.rightSteer : TacxAlpineButtons.leftSteer, levels));
  }

  Future<void> _repeatKeypresses(ControllerButton button, int levels) async {
    if (_isProcessingKeypresses) return;
    final generation = _keypressGeneration;
    _isProcessingKeypresses = true;
    try {
      for (var i = 0; i < levels; i++) {
        await Future.delayed(_keyRepeat);
        if (generation != _keypressGeneration) return;
        unawaited(handleButtonsClicked([button]));
      }
    } finally {
      if (generation == _keypressGeneration) _isProcessingKeypresses = false;
    }
  }

  /// A refusal counts as not written. No reply within [_ackTimeout] counts as
  /// written, as the command went out.
  @override
  Future<bool> writeInclineToDevice(int grade001Pct) async {
    final sink = debugWriteSink;
    if (sink == null && !_hasControlPoint) return false;
    final bytes = tacxAlpineInclineToBytes(grade001Pct);
    final previous = _pendingAck;
    if (previous != null && !previous.isCompleted) previous.complete(null);
    final ack = _pendingAck = Completer<int?>();
    try {
      await (sink ?? _send)(bytes);
    } catch (e, s) {
      if (identical(_pendingAck, ack)) _pendingAck = null;
      recordError(e, s, context: 'TacxAlpine: writeIncline failed');
      return false;
    }
    final code = await ack.future.timeout(_ackTimeout, onTimeout: () => null);
    if (identical(_pendingAck, ack)) _pendingAck = null;
    if (code == null || code == kTacxAlpineSuccess) return true;
    actionStreamInternal.add(
      LogNotification(
        'Tacx Alpine refused incline ${(grade001Pct / 100).toStringAsFixed(1)}%: ${tacxAlpineResultName(code)}',
      ),
    );
    return false;
  }

  @override
  Future<void> disconnect() async {
    _clearJump();
    _keypressGeneration++;
    _isProcessingKeypresses = false;
    await super.disconnect();
  }
}
