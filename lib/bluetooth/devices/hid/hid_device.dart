import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/requirements/android.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:flutter/material.dart' show PopupMenuButton, PopupMenuItem;
import 'package:shadcn_flutter/shadcn_flutter.dart';

class HidDevice extends BaseDevice {
  /// The id of the media keys BikeControl hears from the system, shown as the
  /// "Bluetooth Media Remote". Kept from before the rename so saved keymaps
  /// still match.
  static const String mediaRemoteId = 'HID Device';

  bool get isMediaRemote => uniqueId == mediaRemoteId;

  HidDevice(super.name, {String? uniqueId})
    : super(
        availableButtons: [],
        uniqueId: uniqueId ?? name!,
        supportsLongPress: false,
        icon: LucideIcons.gamepad2,
      );

  /// Its entry in the ignored devices list. HID devices have no BLE id; the
  /// accessibility service knows them by the name Android reports.
  static String ignoredId(String name) => 'hid:$name';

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

  /// Forgets this device and stops taking its keys. On Android only this
  /// device is left alone (the service knows devices by name); it is listed
  /// under the ignored devices, where it can be taken back.
  void ignore() {
    core.connection.disconnect(this, forget: true, persistForget: true);
    if (HostPlatform.isAndroid) {
      unawaited(
        core.settings.addIgnoredDevice(ignoredId(name), name).catchError((Object e, StackTrace s) {
          recordError(e, s, context: 'HidDevice.ignore');
        }),
      );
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
