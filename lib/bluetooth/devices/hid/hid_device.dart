import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:flutter/material.dart' show PopupMenuButton, PopupMenuItem;
import 'package:shadcn_flutter/shadcn_flutter.dart';

class HidDevice extends BaseDevice {
  HidDevice(super.name, {String? uniqueId})
    : super(
        availableButtons: [],
        uniqueId: uniqueId ?? name!,
        supportsLongPress: false,
        icon: LucideIcons.gamepad2,
      );

  @override
  Future<void> connect() {
    isConnected = true;
    return Future.value(null);
  }

  @override
  Widget showInformation(
    BuildContext context, {
    required bool showFull,
    Widget? footer,
    bool showSettingsIcon = true,
    bool showAdditionalInfo = true,
  }) {
    return Row(
      children: [
        Expanded(
          child: super.showInformation(
            context,
            showFull: true,
            footer: footer,
            showSettingsIcon: showSettingsIcon,
            showAdditionalInfo: showAdditionalInfo,
          ),
        ),
        PopupMenuButton(
          itemBuilder: (c) => [
            PopupMenuItem(
              onTap: ignore,
              child: Text(AppLocalizations.of(context).ignore),
            ),
          ],
        ),
      ],
    );
  }

  /// Forgets this device and stops taking keys from HID devices.
  void ignore() {
    core.connection.disconnect(this, forget: true, persistForget: true);
    if (HostPlatform.isAndroid) {
      // The accessibility service takes HID keys for every target.
      core.androidHidKeys.ignoreHidDevices();
    } else if (core.mediaKeyHandler.isMediaKeyDetectionEnabled.value) {
      core.mediaKeyHandler.isMediaKeyDetectionEnabled.value = false;
      core.settings.setMediaKeyDetectionEnabled(false);
    }
  }

  /// Keys only reach BikeControl in the background through its accessibility
  /// service, whatever the target. The Local method is not what matters: the
  /// service can be on without it.
  @visibleForTesting
  bool get showsAccessibilityHint => core.androidHidKeys.needsAccessibility;

  @override
  DeviceSetupNeed? get setupNeed => showsAccessibilityHint ? DeviceSetupNeed.setup : null;

  /// One accessibility service covers every HID device and gamepad.
  @override
  String get setupPromptKey => 'android-accessibility';

  @override
  Future<void> openSetup(BuildContext context) async {
    if (!showsAccessibilityHint) return;
    await AccessibilityRequirement().call(context, () {});
    await core.androidHidKeys.refreshAccessibilityEnabled();
  }

  @override
  List<Widget> showAdditionalInformation(BuildContext context) {
    return [
      if (showsAccessibilityHint)
        Warning(
          children: [
            Text(
              AppLocalizations.of(context).androidAccessibilityHint,
            ).xSmall,
          ],
        ),
    ];
  }
}
