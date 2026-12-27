import 'package:bike_control/utils/click_v2_onboarding.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart' show trainerAppUnlocksZwiftControllers;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/widgets/controller/controller_layout.dart';
import 'package:bike_control/widgets/unlock_toggle.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

class ZwiftClickV2LeftSide extends ZwiftClickV2 {
  ZwiftClickV2LeftSide(super.scanResult)
    : super(
        availableButtons: [
          ZwiftButtons.navigationUp,
          ZwiftButtons.navigationDown,
          ZwiftButtons.navigationLeft,
          ZwiftButtons.navigationRight,
          ZwiftButtons.shiftUpLeft,
        ],
      );

  @override
  List<int> get startCommand => ZwiftConstants.RIDE_ON + ZwiftConstants.RESPONSE_START_CLICK_V2;

  /// Right-side-only normally keeps this puck away through the ignored list.
  /// Should one slip past it, it must still not connect: its handshake would
  /// start the restart loop next to the right side, rebooting the puck every
  /// few seconds.
  @override
  bool get shouldAutoConnect => super.shouldAutoConnect && !core.settings.getClickV2RightSideOnly();

  @override
  bool get isResetting => ClickLogic.isResetting(device.deviceId);

  /// Only the unlock-with-Zwift mode asks the rider to unlock this puck; the
  /// restart workaround reboots it instead.
  @override
  bool get requiresZwiftUnlock => ClickV2Onboarding.unlocksWithZwift && !trainerAppUnlocksZwiftControllers();

  @override
  ControllerLayout get controllerLayout => ControllerLayout(
    aspectRatio: 215 / 252.9,
    shape: ContourShape.pill,
    svgAsset: 'assets/contours/zwift_click_v2_left_side.svg',
    positions: {
      ZwiftButtons.navigationUp: const Offset(0.492, 0.25),
      ZwiftButtons.navigationLeft: const Offset(0.244, 0.44),
      ZwiftButtons.navigationRight: const Offset(0.741, 0.44),
      ZwiftButtons.navigationDown: const Offset(0.492, 0.62),
      ZwiftButtons.shiftUpLeft: const Offset(0.492, 0.87),
    },
  );

  /// The name written to the ignored-devices list alongside the id, and the
  /// only thing that identifies those entries as this puck later — see
  /// [ClickV2Onboarding.chooseUnlockWithZwift], which has to find and un-ignore
  /// them when the rider switches to the mode that needs both sides.
  static const label = 'Zwift Click V2 (left)';

  @override
  String toString() {
    return label;
  }

  /// The card header is the only cue telling the two pucks apart, so the side
  /// has to be readable in the rider's language — otherwise an English "(left)"
  /// sits above translated copy that names the *other* side, and there is no
  /// way to tell which card the copy belongs to. [toString] stays English for
  /// logs and crash reports.
  @override
  String defaultDisplayName(BuildContext context) => context.i18n.deviceSideLeft(super.toString());

  @override
  Future<void> setupHandshake() async {
    // The device is back online, so a ClickLogic-initiated reset (if any) is
    // over — un-mute its entry and notifications again.
    ClickLogic.clearResetting(device.deviceId);
    if (leavesHandshakeToZwift) return;
    if (holdsStartForRouvy()) return;
    markStartedForStatus();
    await sendCommandBuffer(Uint8List.fromList(startCommand));
    if (!ClickV2Onboarding.unlocksWithZwift) {
      await ClickLogic.setupHandshake(services!, device.deviceId, isRight: false);
    }
  }

  @override
  Future<void> disconnect() async {
    // Its next handshake starts the loop again. Until then there is nothing to
    // restart, and every attempt would tell the rider it is restarting.
    ClickLogic.stopRestarts(device.deviceId);
    await super.disconnect();
  }

  @override
  Future<void> processCharacteristic(String characteristic, Uint8List bytes) async {
    if (!ClickV2Onboarding.unlocksWithZwift &&
        characteristic.toUpperCase() == FtmsMdnsConstants.ZWIFT_ASYNC_CHARACTERISTIC_UUID) {
      ClickLogic.observeLockStatus(bytes, deviceId: device.deviceId);
    }
    await super.processCharacteristic(characteristic, bytes);
  }

  @override
  Future<void> processData(Uint8List bytes) async {
    if (!ClickV2Onboarding.unlocksWithZwift) {
      ClickLogic.processData(bytes, services: services!, deviceId: device.deviceId);
    }
    super.processData(bytes);
  }

  @override
  List<ControllerButton> processClickNotification(Uint8List message) {
    final buttons = super.processClickNotification(message);
    return buttons.where((button) => availableButtons.contains(button)).toList();
  }

  @override
  List<Widget> showAdditionalInformation(BuildContext context) {
    return [
      UnlockToggle(device: this),
    ];
  }
}
