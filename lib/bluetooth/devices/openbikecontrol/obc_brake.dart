import 'dart:math' as math;

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_paced_value.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:flutter/foundation.dart';

/// An OpenBikeControl transport (BLE or network) that can carry `0x1A` Brake
/// as a strength to the app connected to it.
abstract interface class BrakeSink {
  /// The app on the other end, once it sent its App Information.
  ValueListenable<AppInfo?> get connectedApp;

  /// An app is attached and a message can go out right now.
  bool get canSendBrake;

  /// Sends a button-state message carrying only `0x1A` = [value].
  Future<void> sendBrake(int value);
}

/// Whether [app] gets `0x1A` as a strength: only when it listed `0x1A` itself.
/// An app that sent an empty list ("all buttons") keeps the plain press.
bool appWantsBrakeStrength(AppInfo app) => app.listsBrake;

/// Sends how hard the rider brakes to the connected OpenBikeControl apps as
/// the strength of `0x1A` Brake — only to apps that listed `0x1A`.
///
/// Each source reports how far its paddles assigned to Brake are pulled, 0
/// (at rest) to 1 (full travel), whichever way. The hardest pull counts: two
/// paddles never go past 100 %.
///
/// Paced as [ObcPacedValueBroadcaster] describes. A released paddle, the last
/// source going away and a used-up command budget all send `0x00`.
class ObcBrakeBroadcaster extends ObcPacedValueBroadcaster<BrakeSink> {
  ObcBrakeBroadcaster({required super.sinks, super.isAllowed, super.minInterval, super.refreshInterval});

  /// Reports how hard [source] brakes: [strength] from 0 (released) to 1.
  void setBrake(Object source, double strength) => report(source, strength.isFinite ? strength.clamp(0.0, 1.0) : 0.0);

  @override
  int get noneValue => OpenBikeProtocolParser.BRAKE_RELEASED;

  @override
  int encode(Iterable<double> amounts) => OpenBikeProtocolParser.encodeBrake(amounts.fold<double>(0.0, math.max));

  @override
  bool isActive(int value) => value != OpenBikeProtocolParser.BRAKE_RELEASED;

  @override
  bool isRepeated(int value) => isActive(value);

  @override
  ValueListenable<AppInfo?> appOf(BrakeSink sink) => sink.connectedApp;

  @override
  bool reaches(BrakeSink sink) {
    final app = sink.connectedApp.value;
    return app != null && sink.canSendBrake && appWantsBrakeStrength(app);
  }

  @override
  Future<void> sendTo(BrakeSink sink, int value) => sink.sendBrake(value);

  @override
  String get errorContext => 'ObcBrake.send';
}
