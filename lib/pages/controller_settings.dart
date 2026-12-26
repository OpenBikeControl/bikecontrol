import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/pages/help_assistant/assistant_entry.dart';
import 'package:bike_control/pages/help_assistant/screen_facts.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/utils/window_size.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/keymap/button_detail.dart';
import 'package:bike_control/widgets/keymap/cockpit_3d_mapping.dart';
import 'package:bike_control/pages/button_edit.dart' show openActionPicker;
import 'package:bike_control/widgets/controller/accessory_action_picker.dart';
import 'package:bike_control/widgets/keymap/mapping.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_input_dialog.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/pages/help_assistant/assistant_suggestions.dart';
import 'package:bike_control/bluetooth/devices/gamepad/gamepad_device.dart';
import 'package:bike_control/bluetooth/devices/gyroscope/gyroscope_steering.dart';
import 'package:bike_control/bluetooth/devices/steering_device.dart';
import 'package:bike_control/bluetooth/incline/manual_incline_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError, screenshotMode, shownKeymapName;
import 'package:bike_control/pages/customize.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/help_article.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_headwind.dart';
import 'package:bike_control/widgets/controller/headwind_section.dart';
import 'package:bike_control/widgets/controller/incline_section.dart';
import 'package:bike_control/widgets/controller/steering_sections.dart';
import 'package:bike_control/widgets/device_script_drawer.dart';
import 'package:bike_control/widgets/emulation_card.dart';
import 'package:bike_control/widgets/ui/loading_widget.dart';
import 'package:bike_control/widgets/ui/pro_badge.dart';
import 'package:bike_control/widgets/ui/small_progress_indicator.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';

class ControllerSettingsPage extends StatefulWidget {
  final BaseDevice device;

  const ControllerSettingsPage({super.key, required this.device});

  @override
  State<ControllerSettingsPage> createState() => _ControllerSettingsPageState();
}

class _ControllerSettingsPageState extends State<ControllerSettingsPage> {
  late final StreamSubscription<BaseDevice> _connectionStateSubscription;

  @override
  void initState() {
    super.initState();
    // The mapping opens on the first button: on a phone its triggers show
    // under it, in a wide window its detail sits beside the list.
    _selection.ensureFor(widget.device);
    // Rebuild when a device signals a state change (e.g. SRAM setup/restore
    // completing) so the device card's panels reflect the new state.
    _connectionStateSubscription = core.connection.connectionStream.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _connectionStateSubscription.cancel();
    _selection.dispose();
    super.dispose();
  }

  /// The master–detail's column and its distance from the window edge.
  static const double _wideColumnWidth = 1240;
  static const double _wideGutter = 24;

  /// Context under this page's [DrawerOverlay]; see the note in [build].
  BuildContext? _overlayContext;
  BuildContext get _sheetContext => _overlayContext ?? context;

  /// The button the mapping shows; in wide windows the detail pane beside the
  /// list follows it.
  final MappingSelection _selection = MappingSelection();

  @override
  Widget build(BuildContext context) => AssistantScreen(
    screen: _assistantScreen,
    child: Builder(builder: _buildPage),
  );

  /// What the assistant gets from this page: which device, its state
  /// (battery, firmware, unlock) and the trainer app its buttons are mapped for.
  AssistantScreenContext _assistantScreen(BuildContext context) {
    final device = widget.device;
    final l10n = AppLocalizations.of(context);
    final trainerApp = core.settings.getTrainerApp();
    return AssistantScreenContext(
      id: AssistantScreenId.deviceDetails,
      name: device is Accessory
          ? l10n.deviceSettings
          : device is SteeringDevice
          ? l10n.steeringPageTitle
          : l10n.controllerSettings,
      details: [
        '$device: ${controllerState(device).join(', ')}',
        trainerApp == null ? 'No trainer app picked' : 'Buttons mapped for: ${shownKeymapName(trainerApp.name)}',
      ],
      suggestions: deviceDetailsSuggestions(
        l10n,
        hasButtons: device is! Accessory,
        needsZwiftUnlock:
            device is ZwiftUnlock &&
            device.requiresZwiftUnlock &&
            (device.buttonState.value.needsUnlock || device.buttonState.value.phase == ZwiftButtonPhase.expiring),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    final device = widget.device;
    final trainerApp = core.settings.getTrainerApp();
    final keymap = core.actionHandler.supportedApp?.keymap;
    final helpArticle = helpArticleFor(context, controller: device, app: trainerApp);

    return DrawerOverlay(
      child: Builder(
        builder: (context) {
          // Everything below is built from THIS context, not the State's: the
          // DrawerOverlay that hosts openDrawer is created right above this
          // Builder, so `State.context` sits outside it and any drawer opened
          // from a helper method that closes over it dies on "No DrawerOverlay
          // found in the widget tree".
          _overlayContext = context;
          // Master–detail from the keymap side-by-side width: the buttons on
          // the left, the picked one's triggers and actions on the right. A
          // pushed page spans the window, so the window's width decides — and
          // the header knows the column it sits over.
          final model3DAsset = Controller3DRegistry.assetFor(device);
          final isController = device is! Accessory && device is! SteeringDevice;
          final hasMapping =
              isController && core.actionHandler.supportedApp != null && mappingButtonsOf(device).isNotEmpty;
          final has3DCockpit = hasMapping && model3DAsset != null;
          final wide = hasMapping && MediaQuery.sizeOf(context).width >= Breakpoints.keymapSideBySide;
          if (wide) _selection.ensureFor(device);
          return Scaffold(
            headers: [
              BkPageHeader(
                title: device is Accessory
                    ? AppLocalizations.of(context).deviceSettings
                    : device is SteeringDevice
                    ? AppLocalizations.of(context).steeringPageTitle
                    : null,
                titleWidget: isController
                    ? device.showInformation(context, showFull: true, showAdditionalInfo: false)
                    : null,
                columnWidth: wide ? _wideColumnWidth : BkPageColumn.defaultMaxWidth,
                columnGutter: wide ? _wideGutter : 16,
              ),
            ],
            child: Builder(
              builder: (context) {
                final mapping = <Widget>[
                  // Button mapping. An accessory — a Headwind fan, a Climb —
                  // has no buttons of its own, so the section would render an
                  // empty mapping table under a heading that promises one.
                  // A steering input has an angle, not buttons: its two
                  // directions and their actions are in [SteeringSections].
                  if (device is! Accessory && device is! SteeringDevice) ...[
                    _buildSectionHeader(
                      AppLocalizations.of(context).buttonMapping,
                      trailing: _buildTrainerLabel(trainerApp == null ? '-' : shownKeymapName(trainerApp.name)),
                    ),
                    const Gap(8),
                    CustomizePage(
                      isMobile: false,
                      filterDevice: widget.device,
                      selection: _selection,
                      master: wide,
                      onChanged: () {
                        if (mounted) setState(() {});
                      },
                    ),
                    const Gap(24),
                  ],
                ];

                final rest = <Widget>[
                  // A Headwind fan: what it is set to, and setting it directly.
                  if (device is WahooKickrHeadwind) ...[
                    HeadwindSection(device: device),
                    const Gap(24),
                  ],

                  // An incline device: what it is tilted to, and how.
                  if (device is ManualInclineDevice) ...[
                    InclineSection(device: device),
                    const Gap(24),
                  ],

                  // What an accessory gets instead: the actions it obeys,
                  // and the controller whose buttons can carry them.
                  if (device is Accessory && device.assignableActions.isNotEmpty) ...[
                    _buildSectionHeader(AppLocalizations.of(context).accessoryActions),
                    const Gap(8),
                    _buildAssignableActions(device),
                    const Gap(24),
                  ],

                  // What steering drives and how it is tuned.
                  if (device is SteeringDevice) ...[
                    SteeringSections(
                      device: device,
                      keymap: keymap,
                      onUpdate: () {
                        if (mounted) setState(() {});
                      },
                    ),
                    const Gap(24),
                  ],

                  // Preferences
                  if (device is! SteeringDevice && device.buildPreferences(context) != null) ...[
                    _buildSectionHeader(AppLocalizations.of(context).preferences),
                    const Gap(8),
                    device.buildPreferences(context)!,
                    const Gap(24),
                  ],

                  // Emulation (debug-only controls for an emulated device)
                  if (kDebugMode && device is BluetoothDevice && core.emulation.isAvailable) ...[
                    if (core.emulation.sessionFor(device.scanResult.deviceId) case final session?) ...[
                      _buildSectionHeader('Emulation'),
                      const Gap(8),
                      EmulationCard(session: session),
                      const Gap(24),
                    ],
                  ],

                  // Actions
                  _buildActions(device, keymap),
                ];

                final deviceCard = _buildDeviceCard(device);
                final showStatusFirst = has3DCockpit && device is ZwiftUnlock && device.showsButtonState;
                final head = <Widget>[
                  if (deviceCard != null && !showStatusFirst) deviceCard,

                  // How-to-connect guide for this controller + the selected app.
                  // Named after both products, so it is left off the
                  // anonymized store boards.
                  if (helpArticle != null && !screenshotMode) ...[
                    if (deviceCard != null && !showStatusFirst) const Gap(12),
                    BkGroupedSection(
                      children: [
                        BkGroupedRow(
                          icon: LucideIcons.bookOpen,
                          title: helpArticle.label,
                          trailing: const Icon(LucideIcons.externalLink, size: 16),
                          onPressed: () => launchUrlString(helpArticle.url),
                        ),
                      ],
                    ),
                  ],
                  if ((deviceCard != null && !showStatusFirst) || (helpArticle != null && !screenshotMode))
                    const Gap(24),
                ];

                if (has3DCockpit) {
                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(wide ? _wideGutter : 16, 16, wide ? _wideGutter : 16, 24),
                    child: BkPageColumn(
                      maxWidth: wide ? _wideColumnWidth : BkPageColumn.defaultMaxWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showStatusFirst && deviceCard != null) ...[deviceCard, const Gap(16)],
                          Cockpit3DMappingView(
                            device: device,
                            key: ValueKey((
                              device.uniqueId,
                              model3DAsset,
                              device.availableButtons.map((b) => b.name).join('\u0000'),
                            )),
                            selection: _selection,
                            wide: wide,
                            onChanged: () {
                              if (mounted) setState(() {});
                            },
                          ),
                          const Gap(24),
                          ...head,
                          ...rest,
                        ],
                      ),
                    ),
                  );
                }

                if (!wide) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: BkPageColumn(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [...head, ...mapping, ...rest],
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(_wideGutter, 16, _wideGutter, 24),
                  child: BkPageColumn(
                    maxWidth: _wideColumnWidth,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 392,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...head, ...mapping, ...rest],
                          ),
                        ),
                        const Gap(24),
                        Expanded(
                          child: KeymapButtonDetail(
                            selection: _selection,
                            onUpdate: () {
                              if (mounted) setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget? _buildDeviceCard(BaseDevice device) {
    if (device is SteeringDevice) {
      return SteeringHeroCard(device: device, keymap: core.actionHandler.supportedApp?.keymap);
    }
    // Only accessories still need a full card. Controller identity and
    // connection details already appear in the page header.
    final details = device is Accessory ? null : device.showAdditionalInformation(_sheetContext);
    if (details != null && details.isEmpty) return null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.card,
        borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
      ),
      child: details == null
          ? device.showInformation(_sheetContext, showFull: true)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: details),
    );
  }

  Widget _buildSectionHeader(String title, {Widget? trailing}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Gap(4),
        Semantics(
          header: true,
          child: Text(
            title,
            style: context.typography.xLarge.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
          ),
        ),
        if (trailing != null) ...[
          const Spacer(),
          trailing,
        ],
      ],
    );
  }

  /// "for MyWhoosh": which app the mapping is for; opens the connection
  /// settings, where the app is chosen.
  Widget _buildTrainerLabel(String name) {
    return Button.ghost(
      onPressed: () => context.push(const TrainerConnectionSettingsPage()),
      child: Text(
        AppLocalizations.of(context).mappingForApp(name),
        style: context.typography.small.copyWith(color: Theme.of(context).colorScheme.mutedForeground),
      ),
    );
  }

  /// The actions an accessory obeys, and the way to actually assign one.
  ///
  /// Nothing here is editable in place: an accessory has no buttons, so these
  /// live on a *controller's* button. The page therefore names them and hands
  /// over to the controller that can carry them — the connected one, since
  /// that is the one the rider can test a mapping on right away.
  /// The connected controllers whose buttons can carry an accessory's actions.
  List<BaseDevice> _accessoryControllers() => core.connection.controllerDevices.where((d) => d.isConnected).toList();

  /// The controller button and press [action] is on, if any.
  AccessoryActionSlot? _accessoryActionSlot(InGameAction action, List<BaseDevice> controllers) {
    final keymap = core.actionHandler.supportedApp?.keymap;
    if (keymap == null) return null;
    for (final controller in controllers) {
      for (final button in controller.availableButtons) {
        for (final trigger in ButtonTrigger.values) {
          if (keymap.getKeyPair(button, trigger: trigger)?.inGameAction == action) {
            return (controller: controller, button: button, trigger: trigger);
          }
        }
      }
    }
    return null;
  }

  /// Puts [action] on [trigger] of [button] of [controller], taking it off
  /// whichever button had it; a null [button] only takes it off.
  Future<void> _assignAccessoryAction(
    InGameAction action,
    BaseDevice controller,
    ControllerButton? button,
    ButtonTrigger? trigger,
  ) async {
    try {
      final current = core.actionHandler.supportedApp?.keymap;
      if (current == null) return;
      final assigned = _accessoryActionSlot(action, _accessoryControllers());
      final editButton = button ?? assigned?.button;
      if (editButton == null) return;
      final editTrigger = button == null ? assigned!.trigger : (trigger ?? ButtonTrigger.singleClick);
      final keymap = await resolveTriggerEdit(
        context,
        keymap: current,
        device: button == null ? assigned!.controller : controller,
        button: editButton,
        trigger: editTrigger,
      );
      if (!mounted || keymap == null) return;
      // A fan speed is a value: keep the one it had, else full speed.
      final previousValue = keymap.keyPairs.firstOrNullWhere((k) => k.inGameAction == action)?.inGameActionValue;
      final value = action == InGameAction.headwindSpeed ? (previousValue ?? 100) : null;
      for (final keyPair in keymap.keyPairs.where((k) => k.inGameAction == action)) {
        keyPair
          ..inGameAction = null
          ..inGameActionValue = null;
      }
      if (button != null) {
        keymap.getOrCreateKeyPair(button, trigger: editTrigger)
          ..physicalKey = null
          ..logicalKey = null
          ..modifiers = []
          ..touchPosition = Offset.zero
          ..androidAction = null
          ..androidIntentAction = null
          ..command = null
          ..screenshotPath = null
          ..inGameAction = action
          ..inGameActionValue = value;
      }
      keymap.signalUpdate();
      persistMappingEdit();
    } catch (e, s) {
      recordError(e, s, context: 'ControllerSettings: assign accessory action $action');
    }
    if (mounted) setState(() {});
  }

  Widget _buildAssignableActions(BaseDevice device) {
    final l = AppLocalizations.of(context);
    final controllers = _accessoryControllers();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BkGroupedSection(
          children: [
            for (final action in device.assignableActions)
              Builder(
                key: ValueKey('accessory-action-${action.name}'),
                builder: (rowContext) {
                  final slot = _accessoryActionSlot(action, controllers);
                  final value = slot == null || action != InGameAction.headwindSpeed
                      ? null
                      : core.actionHandler.supportedApp?.keymap
                            .getKeyPair(slot.button, trigger: slot.trigger)
                            ?.inGameActionValue;
                  return BkGroupedRow(
                    icon: action.icon ?? LucideIcons.circleDot,
                    title: action.title,
                    trailing: Text(
                      slot == null
                          ? l.accessoryActionNoButton
                          : [slot.button.displayName, slot.trigger.title, if (value != null) '$value%'].join(' · '),
                    ).small.muted,
                    chevron: controllers.isNotEmpty,
                    onPressed: controllers.isEmpty
                        ? null
                        : () async {
                            await openActionPicker(
                              context: rowContext,
                              builder: (_) => AccessoryActionPicker(
                                action: action,
                                controllers: controllers,
                                assigned: slot,
                                onAssign: (controller, button, trigger) =>
                                    _assignAccessoryAction(action, controller, button, trigger),
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                  );
                },
              ),
          ],
        ),
        if (controllers.isEmpty) ...[
          const Gap(12),
          Text(l.accessoryNoControllerYet).xSmall.muted,
        ],
      ],
    );
  }

  Future<void> _restoreAssignments(BaseDevice device) async {
    final app = core.actionHandler.supportedApp;
    if (app == null) return;
    final l = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.resetToDefaults),
        content: Text(l.confirmRestoreButtonAssignments(device.displayName(context), shownKeymapName(app.name))),
        actions: [
          Flexible(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l.cancel)),
                DestructiveButton(onPressed: () => Navigator.pop(c, true), child: Text(l.reset)),
              ],
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !identical(app, core.actionHandler.supportedApp)) return;
    app.keymap.resetForDevice(device, template: app.defaultTemplate());
    setState(() {});
    await core.settings.setKeyMap(app);
  }

  Widget _buildActions(BaseDevice device, Keymap? keymap) {
    final noPurchase = !IAPManager.instance.isPurchased.value && !IAPManager.instance.hasActiveSubscription;
    return BkGroupedSection(
      dividerIndent: BkGroupedSection.inset + BkIconTile.defaultSize + BkGroupedRow.gap,
      children: [
        // Tells two controllers of the same kind apart.
        if (device is BluetoothDevice)
          BkGroupedRow(
            key: const ValueKey('controller-rename'),
            icon: LucideIcons.pencil,
            title: AppLocalizations.of(context).rename,
            onPressed: () => _rename(device),
          ),
        // The controller's own buzz on every shift, for the ones that can.
        if ((device is ZwiftDevice && device.canVibrate) || (device is GamepadDevice && device.canRumble))
          BkGroupedRow(
            key: const ValueKey('controller-vibration'),
            icon: LucideIcons.vibrate,
            title: AppLocalizations.of(context).enableVibrationFeedback,
            trailing: Switch(value: core.settings.getVibrationEnabled(), onChanged: (_) => _toggleVibration()),
            onPressed: _toggleVibration,
          ),
        // Same reason the mapping section is hidden: there is nothing to reset
        // for a device that never had a mapping.
        if (keymap != null && device is! Accessory)
          BkGroupedRow(
            icon: LucideIcons.rotateCcw,
            title: AppLocalizations.of(context).resetToDefaults,
            onPressed: () => _restoreAssignments(device),
          ),
        Builder(
          builder: (context) {
            return _buildActionButton(
              icon: LucideIcons.fileCode,
              label: AppLocalizations.of(context).runScript,
              badge: noPurchase ? const ProBadge() : null,
              onTap: () async {
                if (noPurchase) {
                  await IAPManager.instance.purchaseFullVersion(context);
                  return;
                }
                openDrawer(
                  context: _sheetContext,
                  position: OverlayPosition.end,
                  builder: (c) => DeviceScriptDrawer(deviceType: device.runtimeType.toString()),
                );
              },
            );
          },
        ),
        if (device is GyroscopeSteering)
          // The phone is not a device to forget: steering with it is a
          // setting, and this is the way back out of it.
          BkGroupedRow(
            key: const ValueKey('steering-turn-off'),
            icon: LucideIcons.power,
            title: AppLocalizations.of(context).steeringTurnOff,
            onPressed: () {
              core.settings.setPhoneSteeringEnabled(false);
              core.connection.toggleGyroscopeSteering(false);
              Navigator.of(context).maybePop();
            },
          )
        else if (_isRemembered(device))
          // A remembered controller is a picture of a device, not a device:
          // there is no link to drop, so both disconnect variants collapse
          // into the one thing that can actually be done to it.
          LoadingWidget(
            futureCallback: () async {
              await core.connection.forgetRemembered(device.uniqueId);
              if (mounted) Navigator.of(context).pop();
            },
            renderChild: (isLoading, tap) => _buildActionButton(
              icon: LucideIcons.trash2,
              label: AppLocalizations.of(context).forget,
              isLoading: isLoading,
              isDestructive: true,
              onTap: tap,
            ),
          )
        else ...[
          LoadingWidget(
            futureCallback: () async {
              await core.connection.disconnectForSession(device);
              if (mounted) Navigator.of(context).pop();
            },
            renderChild: (isLoading, tap) => _buildActionButton(
              icon: LucideIcons.bluetoothOff,
              label: AppLocalizations.of(context).disconnectAndForgetForThisSession,
              isLoading: isLoading,
              onTap: tap,
            ),
          ),
          LoadingWidget(
            futureCallback: () async {
              await core.connection.disconnect(device, forget: true, persistForget: true);
              if (mounted) Navigator.of(context).pop();
            },
            renderChild: (isLoading, tap) => _buildActionButton(
              icon: LucideIcons.trash2,
              label: AppLocalizations.of(context).disconnectAndForget,
              isLoading: isLoading,
              isDestructive: true,
              onTap: tap,
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _rename(BaseDevice device) async {
    final l = AppLocalizations.of(context);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => _RenameDialog(
        title: l.rename,
        initial: device.customName ?? '',
        placeholder: device.defaultDisplayName(context),
      ),
    );
    if (name == null) return;
    await core.settings.setDeviceName(device.uniqueId, name);
    core.connection.signalChange(device);
    if (mounted) setState(() {});
  }

  Future<void> _toggleVibration() async {
    await core.settings.setVibrationEnabled(!core.settings.getVibrationEnabled());
    if (mounted) setState(() {});
  }

  /// True for a controller that only exists as a remembered stand-in — no live
  /// device has taken it over, so nothing is connected to disconnect from.
  bool _isRemembered(BaseDevice device) => core.connection.offlineControllers.any((d) => d.uniqueId == device.uniqueId);

  /// One action as a grouped row; destructive ones in red (words and icon).
  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool isLoading = false,
    bool isDestructive = false,
    Widget? trailing,
    Widget? badge,
  }) {
    final danger = isDestructive ? BkStatusColors.of(context).danger : null;
    return BkGroupedRow(
      leading: BkIconTile(icon: icon, color: danger),
      title: label,
      titleColor: danger,
      badge: badge,
      trailing: isLoading ? SmallProgressIndicator() : trailing,
      chevron: trailing == null && !isLoading,
      onPressed: onTap,
    );
  }
}

/// Asks for a controller's name; left empty, it goes back to its own.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.title, required this.initial, required this.placeholder});

  final String title;
  final String initial;
  final String placeholder;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return BkInputDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        placeholder: Text(widget.placeholder),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        Button.outline(onPressed: () => Navigator.of(context).pop(), child: Text(l.cancel)),
        Button.primary(onPressed: _submit, child: Text(l.ok)),
      ],
    );
  }
}
