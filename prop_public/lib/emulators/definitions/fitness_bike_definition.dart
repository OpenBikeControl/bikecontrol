import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prop/emulators/ble_definition.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/transports/ble_trainer_transport.dart';
import 'package:prop/transports/trainer_transport.dart';
import 'package:universal_ble/universal_ble.dart';

/// FitnessDircon implements a virtual Fitness Machine (bike) that apps like
/// Zwift and MyWhoosh can connect to via the DirCon (Direct Connect) protocol.
///
/// Architecture mirrors SHIFTR's `DirConManager` (DirConManager.cpp):
/// - Exposes FTMS, Cycling Power and Zwift Custom services as the source of
///   truth (it is not a passthrough).
/// - Translates FTMS Control Point and Zwift Sync (`ZWIFT_SYNC_RX`) writes
///   into FTMS Control Point writes on the connected physical trainer.
/// - Implements proper Zwift virtual shifting (Sync command 0x04/0x2A) using
///   gear ratios + `Calculations` physics, not slope-byte rewriting.
/// - Pushes synthetic `ZWIFT_ASYNC` (LEB128) and `INDOOR_BIKE_DATA`
///   notifications to the connected client at 1 Hz.
class FitnessBikeDefinition extends BleDefinition {
  bool Function()? offerRoadFeel, zwiftRoadFeel, reportGearToApp, gearIndexPageUnwrapped;
  bool Function()? readTrainerOwnGear, useTrainerOwnGears, resetTrainerOwnGear;
  int? get trainerOwnPowerW => null;
  int? get trainerOwnCadenceRpm => null;
  int? get trainerOwnHeartRateBpm => null;
  bool get hasTrainerOwnGearSource => false;
  bool get hasTrainerOwnGearService => false;
  bool get trainerShiftsByItself => false;
  bool get trainerShifterConnected => false;
  bool get isManualErg => false;
  String? get trainerOwnGearSummary => null;
  String? get foreignControlSummary => null;
  final foreignControllerSuspected = ValueNotifier(false);
  final appSendsNoWind = ValueNotifier(false);
  final trainerGearsInEffect = ValueNotifier(false);
  final trainerOwnShifter = ValueNotifier<({String name})?>(null);
  final trainerOwnGear = ValueNotifier<TrainerOwnGear?>(null);
  TrainerOwnGear? get shownTrainerOwnGear => null;
  void reportTrainerOwnGear(TrainerOwnGear? gear) {}
  void syncTrainerOwnGear() {}

  final BleDevice connectedDevice;
  final List<BleService> connectedDeviceServices;
  final ValueNotifier<String> data;

  /// When true, the Zwift Play custom service is included in [serviceUUIDs]
  /// and thus advertised alongside FTMS / Cycling Power. The outer app sets
  /// this to true only when the user-selected trainer app is Zwift — other
  /// apps don't consume the Zwift service, and advertising it would just add
  /// noise to their scan results and occasionally confuse their pairing flows.
  final bool shouldAdvertiseZwift;

  /// Upstream I/O transport. Defaults to BLE via the device's id.
  final TrainerTransport transport;

  FitnessBikeDefinition({
    required this.connectedDevice,
    required this.connectedDeviceServices,
    required this.data,
    this.shouldAdvertiseZwift = false,
    TrainerTransport? transport,
  }) : transport = transport ?? BleTrainerTransport(connectedDevice.deviceId);

  // ===========================================================================
  // BLE Service / characteristic UUIDs
  // ===========================================================================

  static const String FITNESS_MACHINE_SERVICE_UUID = '00001826-0000-1000-8000-00805f9b34fb';
  static const String CYCLING_POWER_SERVICE_UUID = '00001818-0000-1000-8000-00805f9b34fb';

  static const String FITNESS_MACHINE_FEATURE_UUID = '00002acc-0000-1000-8000-00805f9b34fb';
  static const String INDOOR_BIKE_DATA_UUID = '00002ad2-0000-1000-8000-00805f9b34fb';
  static const String SUPPORTED_INCLINATION_RANGE_UUID = '00002ad5-0000-1000-8000-00805f9b34fb';
  static const String SUPPORTED_RESISTANCE_LEVEL_RANGE_UUID = '00002ad6-0000-1000-8000-00805f9b34fb';
  static const String SUPPORTED_POWER_RANGE_UUID = '00002ad8-0000-1000-8000-00805f9b34fb';
  static const String FITNESS_MACHINE_CONTROL_POINT_UUID = '00002ad9-0000-1000-8000-00805f9b34fb';
  static const String FITNESS_MACHINE_STATUS_UUID = '00002ada-0000-1000-8000-00805f9b34fb';
  static const String TRAINING_STATUS_UUID = '00002ad3-0000-1000-8000-00805f9b34fb';

  static const String DEVICE_INFORMATION_CHARACTERISTIC_MANUFACTURER_NAME = "00002a29-0000-1000-8000-00805f9b34fb";
  static const String DEVICE_INFORMATION_CHARACTERISTIC_FIRMWARE_REVISION = "00002a26-0000-1000-8000-00805f9b34fb";
  static const String DEVICE_INFORMATION_CHARACTERISTIC_SERIAL_NUMBER = "00002a25-0000-1000-8000-00805f9b34fb";

  static const String CYCLING_POWER_MEASUREMENT_UUID = '00002a63-0000-1000-8000-00805f9b34fb';
  static const String CYCLING_POWER_FEATURE_UUID = '00002a64-0000-1000-8000-00805f9b34fb';

  /// Kept for external consumers (e.g. ProxyDircon) — this class no longer
  /// exposes a Heart Rate service itself.
  static const String HEART_RATE_MEASUREMENT_UUID = '00002a37-0000-1000-8000-00805f9b34fb';

  ValueListenable<double> bicycleWeightKg = ValueNotifier(10.0);

  ValueListenable<double> riderWeightKg = ValueNotifier(70.0);

  static List<double> defaultGearRatios = [];

  @override
  // TODO: implement advertiseServiceUUIDs
  List<String> get advertiseServiceUUIDs => throw UnimplementedError();

  @override
  List<BleCharacteristic> getCharacteristics(String serviceUUID) {
    // TODO: implement getCharacteristics
    throw UnimplementedError();
  }

  @override
  void onNotification(String characteristic, Uint8List bytes) {
    // TODO: implement onNotification
  }

  @override
  void onWriteRequest(String characteristicUUID, List<int> characteristicData) {
    // TODO: implement onWriteRequest
  }

  @override
  // TODO: implement serviceUUIDs
  List<String> get serviceUUIDs => throw UnimplementedError();

  int get maxGear => 13;

  get cadenceRpm => null;

  get speedKph => null;

  get powerW => null;

  get heartRateBpm => null;

  get trainerMode => null;

  get ergTargetPower => null;

  get currentGear => null;

  get targetPowerW => null;

  get gearRatio => null;

  ValueNotifier<List<double>> get gearRatios => ValueNotifier([]);

  ValueNotifier get virtualShiftingMode => ValueNotifier(false);

  ValueNotifier get trainerFeature => ValueNotifier(false);

  ValueListenable<bool> get gradeSmoothingEnabled => ValueNotifier(false);

  int get neutralGear => 0;

  /// The delivery the trainer is actually driven over: the rider's
  /// [controlProtocolOverride] when set, otherwise auto-detection.
  TrainerControlProtocol get controlProtocol => TrainerControlProtocol.ftms;

  /// The rider's forced delivery, or null for auto.
  TrainerControlProtocol? get controlProtocolOverride => null;

  /// Every delivery this trainer can actually carry.
  Set<TrainerControlProtocol> get supportedControlProtocols => const {};

  void setControlProtocolOverride(TrainerControlProtocol? p) {}

  /// The mode virtual shifting is actually driven with, which can differ from
  /// the saved [virtualShiftingMode].
  VirtualShiftingMode get effectiveVirtualShiftingMode => VirtualShiftingMode.targetPower;

  /// The mode auto-selection would pick for this trainer.
  VirtualShiftingMode get defaultVirtualShiftingMode => VirtualShiftingMode.targetPower;

  /// Hands the virtual-shifting mode back to auto-selection.
  void useDefaultVirtualShiftingMode() {}

  /// Compact FTMS capability line for the support bundle.
  String get ftmsCapabilitySummary => '';

  /// The cadence the resistance calculation actually uses.
  int get filteredCadence => 0;

  /// Compact Zwift-Sync handshake line for the support bundle; 'n/a' when the
  /// trainer does not speak it.
  String get zwiftHandshakeSummary => 'n/a';

  String? get trainerLinkSummary => null;

  /// Compact native gear-acknowledgement line for the support bundle; 'n/a'
  /// when the trainer does not speak it.
  String get gearEchoSummary => 'n/a';

  /// How the gear echo watchdog resolved, or null while nothing is wrong.
  final ValueNotifier<ZwiftGearEchoVerdict?> gearEchoVerdict = ValueNotifier<ZwiftGearEchoVerdict?>(null);

  /// Whether the trainer refused to start grade simulation.
  final ValueNotifier<bool> trackResistanceRefused = ValueNotifier<bool>(false);

  /// The most recent upstream control write, or null before the first one.
  ControlWriteResult? get lastControlWrite => null;

  /// Rider metrics sourced by the app rather than the trainer.
  void setExternalHeartRate(int? bpm) {}

  void setExternalCadence(int? rpm) {}

  void setExternalPower(int? watts) {}

  List<String>? get trainerFtmsMachineFeatureFlagNames => null;

  List<String>? get trainerFtmsTargetSettingFlagNames => null;

  Future<void>? probeTrainerFeatures() async {}

  void setMaxGear(int maxGear) {}

  void setBicycleWeightKg(double bikeWeightKg) {}

  void setRiderWeightKg(double riderWeightKg) {}

  void setGradeSmoothingEnabled(bool gradeSmoothing) {}

  void setVirtualShiftingMode(VirtualShiftingMode mode) {}

  void setGearRatios(List<double> list) {}

  void setManualErgPower(param0) {}

  bool shiftUp({bool keepErg = false}) {
    return false;
  }

  bool shiftDown({bool keepErg = false}) {
    return false;
  }

  bool get resumesVirtualShiftingAfterErg => false;
  void exitErgMode({bool toVirtualShifting = false}) {}

  void adjustIntensity(double d) {}

  bool supportsVirtualShiftingMode(VirtualShiftingMode value) {
    return false;
  }

  static List<double> defaultGearRatiosFor(int count) {
    return [];
  }

  void setGearRatio(int gear, double v) {}

  void resetGearRatios() {}

  bool setTargetGear(int i, {bool keepErg = false}) => false;

  // FAKE placeholder UUID.
  static const String FEC_BLE_SERVICE_UUID = '00000000-0000-0000-0000-0000000000c0';

  final ValueNotifier<bool> _cadenceFilterEnabledN = ValueNotifier(false);
  ValueListenable<bool> get cadenceFilterEnabled => _cadenceFilterEnabledN;
  void setCadenceFilterEnabled(bool enabled) {
    _cadenceFilterEnabledN.value = enabled;
  }

  bool _frontShiftEnabled = false;
  static const double minChainringTeeth = 20;
  static const double maxChainringTeeth = 99;
  double _smallChainringTeeth = 34;
  double? _middleChainringTeeth;
  double _largeChainringTeeth = 50;
  final ValueNotifier<FrontRing> _frontRingN = ValueNotifier<FrontRing>(FrontRing.small);
  ValueListenable<FrontRing> get frontRing => _frontRingN;
  double get smallChainringTeeth => _smallChainringTeeth;
  double? get middleChainringTeeth => _middleChainringTeeth;
  double get largeChainringTeeth => _largeChainringTeeth;

  List<FrontRing> get _frontRings => [
    FrontRing.small,
    if (_middleChainringTeeth != null) FrontRing.middle,
    FrontRing.large,
  ];

  /// The rings' teeth, smallest first: two or three.
  List<double> get chainringTeeth => [
    _smallChainringTeeth,
    if (_middleChainringTeeth case final middle?) middle,
    _largeChainringTeeth,
  ];

  /// The ring in use, counted from 1 at the smallest.
  int get frontPosition => _frontRings.indexOf(_frontRingN.value) + 1;
  double get activeChainringTeeth => chainringTeeth[frontPosition - 1];
  bool get frontShiftEnabled => _frontShiftEnabled;

  void setFrontShiftEnabled(bool enabled) {
    _frontShiftEnabled = enabled;
    if (!enabled) _frontRingN.value = FrontRing.small;
  }

  void setChainringTeeth(num small, num large, {num? middle}) {
    _smallChainringTeeth = small.toDouble();
    _middleChainringTeeth = middle?.toDouble();
    _largeChainringTeeth = large.toDouble();
    _frontRingN.value = FrontRing.small;
  }

  Future<bool> writeClimbInclineUpstream(int grade001Pct) async => false;

  void subscribeToTrainer() {}

  /// Test seam: stubbed.
  void setDebugValues() {}

  final ValueNotifier<int> _simGradeN = ValueNotifier<int>(0);
  ValueListenable<int> get simGrade => _simGradeN;

  final ValueNotifier<int> _appGradeN = ValueNotifier<int>(0);

  /// The grade the trainer app sent, before BikeControl's own adjustments.
  ValueListenable<int> get appGrade => _appGradeN;

  /// Cadence below which a manual ERG lock counts as stopped, rpm.
  static const int powerLockReleaseCadenceRpm = 25;

  /// How long the cadence has to stay below [powerLockReleaseCadenceRpm].
  static const Duration powerLockReleaseAfter = Duration(seconds: 3);

  bool _powerLockAutoRelease = true;

  /// Whether a manual ERG lock lets go when the rider stops pedalling.
  bool get powerLockAutoRelease => _powerLockAutoRelease;

  void setPowerLockAutoRelease(bool enabled) => _powerLockAutoRelease = enabled;

  /// Called after a manual ERG lock was released for low cadence.
  void Function()? onPowerLockReleased;

  bool get supportsClimbRelay => false;

  static const int minGear = 1;

  /// Per-trainer scale on every gear's resistance, in percent.
  static const int defaultDifficultyPct = 100;
  static const int minDifficultyPct = 50;
  static const int maxDifficultyPct = 200;

  final ValueNotifier<int> _difficultyPctN = ValueNotifier<int>(defaultDifficultyPct);
  ValueListenable<int> get difficultyPct => _difficultyPctN;
  void setDifficultyPct(int pct) {
    _difficultyPctN.value = pct.clamp(minDifficultyPct, maxDifficultyPct);
  }

  /// The rider's real chain on the trainer (chainring / cog).
  double _realChainRatio = 2.0;
  double get realChainRatio => _realChainRatio;
  void setRealChainRatio(double ratio, {bool? setByRider}) {
    _realChainRatio = ratio;
  }

  final ValueNotifier<ChainPositionHint> _chainPositionHintN = ValueNotifier(ChainPositionHint.none);
  ValueListenable<ChainPositionHint> get chainPositionHint => _chainPositionHintN;

  final ValueNotifier<double?> _estimatedChainRatioN = ValueNotifier<double?>(null);
  ValueListenable<double?> get estimatedChainRatio => _estimatedChainRatioN;

  bool get isSmartBike => false;

  /// Whether the trainer's native shifting was switched off for this session.
  bool get forcedOffNativeShifting => false;

  /// Compact support-bundle lines; null when there is nothing to report.
  String? get ftmsStartSummary => null;
  String? get ergFollowSummary => null;

  /// The last ERG target the rider rode, in watts.
  int? get lastErgTarget => null;

  /// Holds the trainer at [grade001Pct] (0.01 % units) for calibration.
  void setCalibrationGrade(int grade001Pct) {}

  TrainerControlSnapshot captureControlState() => const TrainerControlSnapshot();

  void restoreControlState(TrainerControlSnapshot snapshot) {}

  bool toggleFrontChainring({bool keepErg = false}) {
    if (!_frontShiftEnabled) return false;
    _frontRingN.value = _frontRings[frontPosition % _frontRings.length];
    return true;
  }
}

/// Outcome of the most recent control write sent upstream to the trainer.
class ControlWriteResult {
  final DateTime at;
  final bool ok;
  final String op;
  const ControlWriteResult({required this.at, required this.ok, required this.op});
}

/// How the gear echo watchdog resolved, once a trainer has ignored enough
/// native gear commands — see [FitnessBikeDefinition.gearEchoVerdict].
enum ZwiftGearEchoVerdict {
  /// Delivery moved to FTMS automatically.
  fellBackToFtms,

  /// The trainer has no FTMS Control Point; the native path stays.
  noFtmsToFallBackTo,

  /// The rider forced a protocol; that choice is kept.
  riderOverrideKept,
}

enum FrontRing { small, middle, large }

/// Where the rider's real chain sits on the trainer, when it is far enough off
/// the middle to hurt virtual shifting.
enum ChainPositionHint { none, veryBigGear, verySmallGear }

/// What the trainer was doing (ERG and its target, or a grade), to hand back
/// after a calibration run.
class TrainerControlSnapshot {
  const TrainerControlSnapshot();
}

enum TrainerMode { ergMode, simMode, simModeVirtualShifting }

enum VirtualShiftingMode { targetPower, trackResistance, basicResistance }

/// The wire a trainer's control commands are delivered over.
enum TrainerControlProtocol { ftms, fec, zwiftHub, wahooCps }
