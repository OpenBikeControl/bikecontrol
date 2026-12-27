import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_paced_value.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';

/// An OpenBikeControl transport (BLE or network) that can carry the `0x1C`
/// Look Around value to the app connected to it.
abstract interface class LookAroundSink {
  /// The app on the other end, once it sent its App Information.
  ValueListenable<AppInfo?> get connectedApp;

  /// An app is attached and a message can go out right now.
  bool get canSendLookAround;

  /// Sends a button-state message carrying only `0x1C` = [value].
  Future<void> sendLookAround(int value);
}

/// Whether [app] gets `0x1C` at all: only when it listed it in its App
/// Information. An app that predates it may reject a message with an ID it
/// doesn't know, and one that sent an empty list ("all buttons") did not ask
/// for it either.
bool appWantsLookAround(AppInfo app) => app.supportsLookAround;

/// Whether [button] has analog travel Look Around can be read from: the
/// paddles of the Zwift Play and Zwift Ride, and gamepad sticks and triggers.
/// Every other button only knows pressed and released, which says nothing
/// about how far to look.
bool carriesLookAround(ControllerButton button) =>
    ZwiftPaddle.isPaddle(button) || GamepadDevice.isAnalogAxisButton(button);

/// Whether the active keymap puts Look Around on [button], on any trigger.
/// Such an input is read as travel only: it presses nothing and steers
/// nothing (the protocol forbids both for an input assigned to `0x1C`).
bool isAssignedToLookAround(ControllerButton button) => isAssignedTo(button, InGameAction.lookAround);

/// Whether the active keymap puts [action] on [button], on any trigger.
bool isAssignedTo(ControllerButton button, InGameAction action) {
  final keymap = core.actionHandler.supportedApp?.keymap;
  if (keymap == null) return false;
  return keymap.getKeyPairs(button).any((kp) => kp.inGameAction == action);
}

/// What a *press* mapped to Look Around comes to: nothing. `0x1C` is a value,
/// and a button that only knows pressed and released has none to send (its
/// `0x01` is a no-op for the app). The paddles never get here: assigned to
/// Look Around they stream their travel instead of pressing.
const lookAroundNeedsAnalogInput = 'Look Around needs a paddle or stick with analog travel';

/// The look amount of paddles tilted by [amounts], each its own signed
/// travel (−1 fully left, +1 fully right): their sum, kept within −1..+1.
double lookAmount(Iterable<double> amounts) => amounts.fold(0.0, (sum, a) => sum + a).clamp(-1.0, 1.0);

/// The same budget a button press runs on: looking stops once the daily
/// command limit is used up. Updates themselves don't spend commands.
bool obcLookAroundAllowed() => obcAnalogValueAllowed();

/// Sends how far the rider looks to the side to the connected OpenBikeControl
/// apps as `0x1C` Look Around — only to apps that listed `0x1C`.
///
/// One paddle looks both ways: each source reports the signed travel of its
/// paddles assigned to Look Around, tilted left negative and right positive.
/// Several sources (two Zwift Play pods) add up, see [lookAmount].
///
/// Paced as [ObcPacedValueBroadcaster] describes. Released paddles send
/// `0x80`; `0x00` goes out when the last source goes away or looking is no
/// longer allowed.
class ObcLookAroundBroadcaster extends ObcPacedValueBroadcaster<LookAroundSink> {
  ObcLookAroundBroadcaster({
    required super.sinks,
    super.isAllowed = obcLookAroundAllowed,
    super.minInterval,
    super.refreshInterval,
  });

  /// Reports where [source] looks: [amount] from −1 (fully left) to +1 (fully
  /// right), 0 at rest, which keeps looking straight ahead.
  void setLook(Object source, double amount) => report(source, amount.isFinite ? amount.clamp(-1.0, 1.0) : 0.0);

  @override
  int get noneValue => OpenBikeProtocolParser.LOOK_AROUND_NONE;

  @override
  int encode(Iterable<double> amounts) => OpenBikeProtocolParser.encodeLookAround(lookAmount(amounts));

  @override
  bool isActive(int value) => value >= 0x02 && value <= 0xFE;

  @override
  bool isRepeated(int value) => isActive(value) && value != OpenBikeProtocolParser.LOOK_AROUND_CENTER;

  @override
  ValueListenable<AppInfo?> appOf(LookAroundSink sink) => sink.connectedApp;

  @override
  bool reaches(LookAroundSink sink) {
    final app = sink.connectedApp.value;
    return app != null && sink.canSendLookAround && appWantsLookAround(app);
  }

  @override
  Future<void> sendTo(LookAroundSink sink, int value) => sink.sendLookAround(value);

  @override
  String get errorContext => 'ObcLookAround.send';
}
