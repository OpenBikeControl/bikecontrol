import 'dart:io' show Platform;

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/services/overlay/android_overlay_controller.dart';
import 'package:bike_control/services/overlay/desktop_overlay_controller.dart';
import 'package:bike_control/services/overlay/ios_overlay_controller.dart';
import 'package:bike_control/services/overlay/trainer_overlay_controller.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/requirements/multi.dart' show Target;
import 'package:flutter/foundation.dart';

class TrainerOverlayService {
  TrainerOverlayService._();
  static TrainerOverlayController? _instance;

  static TrainerOverlayController forCurrentPlatform() {
    return _instance ??= _build();
  }

  /// Whether this platform can draw an overlay at all — i.e. whether
  /// [forCurrentPlatform] would hand back something other than a no-op.
  /// Answered without building a controller, so callers on a hot path (the
  /// home screen rebuilds on every BLE event) don't spin up platform channels
  /// just to ask.
  static bool get isSupportedPlatform {
    if (debugSupportedPlatform case final supported?) return supported;
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows || Platform.isLinux;
  }

  /// Stands in for the host platform's answer to [isSupportedPlatform], so a
  /// test reads the same on every machine it runs on. Null outside tests.
  @visibleForTesting
  static bool? debugSupportedPlatform;

  static TrainerOverlayController _build() {
    if (kIsWeb) return NoOpOverlayController();
    if (Platform.isAndroid) return AndroidOverlayController();
    if (Platform.isIOS) return IosOverlayController();
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) return DesktopOverlayController();
    return NoOpOverlayController();
  }

  @visibleForTesting
  static void resetForTest() {
    _instance = null;
  }

  /// Stands a fake controller in for the platform one, so [enableTrainerOverlay]
  /// can be exercised without a real window, Live Activity or draw-over grant.
  @visibleForTesting
  static void setForTest(TrainerOverlayController controller) {
    _instance = controller;
  }
}

/// Whether the gear overlay can be offered for [device] at all: the platform
/// can draw one, the trainer app runs on this device (an overlay cannot be
/// drawn over an app on another device) or [overlayOverOtherApps] holds, and
/// BikeControl is computing gears (a virtual-shifting session).
bool trainerOverlayOffered(ProxyDevice device) {
  if (!TrainerOverlayService.isSupportedPlatform) return false;
  if (core.settings.getLastTarget() != Target.thisDevice && !overlayOverOtherApps(core.settings.getTrainerApp())) {
    return false;
  }
  return device.fitnessBike != null;
}

/// Whether the overlay is worth offering to keep the ride's numbers in view
/// over whatever else runs on this phone: on Android, with a trainer app
/// BikeControl reaches over Bluetooth alone (Grimpa, say). That app runs on
/// another device, so this phone is free for other apps while BikeControl
/// shifts in the background — and the overlay draws over any of them.
bool overlayOverOtherApps(SupportedApp? app) =>
    HostPlatform.isAndroid && app != null && app.reachedOverBluetoothOnly;

/// Whether the overlay, switched on in an earlier session, should open by
/// itself for [device] now: whenever the switch is offered for it and the
/// trainer is connected. Deliberately the same test as the switch, not the
/// advert-based [ProxyDevice.isSmartTrainer] — a Van Rysel D100 is found by
/// its name with no services in the advert, and its overlay never reopened on
/// launch while the switch still read "on" (support fccde7cf).
bool trainerOverlayAutoShowReady(BaseDevice device) {
  if (device is! ProxyDevice || !device.isConnected) return false;
  return trainerOverlayOffered(device);
}

/// Puts the gear overlay on screen for [device] and persists the choice.
///
/// The one enable path in the app: the Overlay section's switch and the home
/// screen's gear-overlay step both run it, so they cannot drift on what
/// "enabled" means. The persisted flag is written only when the platform actually put
/// something on screen — on Android [TrainerOverlayController.show] asks for
/// the draw-over permission first, and a rider who declines must not end up
/// with a setting that claims an overlay they cannot see.
Future<OverlayShowResult> enableTrainerOverlay(ProxyDevice device) async {
  // No Virtual Shifting session means no BikeControl-computed gear, so there
  // is nothing to draw. Callers gate on this too; this is the backstop.
  final definition = device.fitnessBike;
  if (definition == null) {
    return const OverlayShowResult.fail(OverlayShowFailure.unknown);
  }

  final result = await TrainerOverlayService.forCurrentPlatform().show(
    definition,
    core.settings.getOverlayFields(),
    liveDef: device.liveFitnessBike,
  );
  if (result.ok) await core.settings.setOverlayEnabled(true);
  return result;
}
