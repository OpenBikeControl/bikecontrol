import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/zwift/ride_controller_press.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/widgets/ui/bk_input_dialog.dart';
import 'dart:async';
import 'dart:io';

import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show shownKeymapName;
import 'package:bike_control/pages/help_assistant/assistant_entry.dart';
import 'package:bike_control/pages/touch_area.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/actions/screenshot_folder.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/bike_control.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/my_whoosh.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/action_groups.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/my_whoosh_emotes.dart';
import 'package:bike_control/widgets/custom_keymap_selector.dart';
import 'package:bike_control/widgets/go_pro_dialog.dart';
import 'package:bike_control/widgets/keymap/action_group_title.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/trainer_app_logo.dart';
import 'package:bike_control/widgets/keymap/attached_below.dart';
import 'package:bike_control/widgets/keymap/hold_action_warning.dart';
import 'package:bike_control/widgets/keymap/mapping.dart';
import 'package:bike_control/widgets/ui/button_widget.dart';
import 'package:bike_control/widgets/ui/colored_title.dart';
import 'package:bike_control/widgets/ui/connection_method.dart';
import 'package:bike_control/widgets/ui/pro_badge.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/widgets/ui/warning.dart';
import 'package:dartx/dartx.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../bluetooth/devices/base_device.dart';
import '../bluetooth/devices/zwift/zwift_clickv2_right_side.dart';

class ButtonEditPage extends StatefulWidget {
  final Keymap keymap;
  final BaseDevice device;
  final KeyPair keyPair;
  final ButtonTrigger trigger;
  final VoidCallback onUpdate;

  /// Laid out in place (the wide button mapping's detail pane) instead of in
  /// its drawer: no head or close, the page scrolls it, and the actions sit
  /// in a grid under their group headers. It edits only the key pair it was
  /// built with; the pane rebuilds it for another button.
  final bool embedded;

  /// Called after the hold-only action on this click moved to the button's
  /// long press (see [HoldActionWarning]). Without it the drawer closes.
  final VoidCallback? onMovedToLongPress;

  /// Edits one direction of a steering input (phone steering, Elite Sterzo):
  /// the drawer is headed by that direction, not a button, and says nothing
  /// of triggers — an angle is held past the dead zone, never clicked.
  final ({IconData icon, String label})? steeringInput;
  const ButtonEditPage({
    super.key,
    required this.keyPair,
    required this.device,
    required this.onUpdate,
    required this.keymap,
    required this.trigger,
    this.embedded = false,
    this.onMovedToLongPress,
    this.steeringInput,
  });

  @override
  State<ButtonEditPage> createState() => _ButtonEditPageState();
}

class _ButtonEditPageState extends State<ButtonEditPage> {
  late KeyPair _keyPair;
  late final ScrollController _scrollController = ScrollController();
  final double baseHeight = 66;
  bool _bumped = false;

  void _triggerBump() async {
    setState(() {
      _bumped = true;
    });

    await Future.delayed(const Duration(milliseconds: 150));

    if (mounted) {
      setState(() {
        _bumped = false;
      });
    }
  }

  late StreamSubscription<BaseNotification> _actionSubscription;

  bool get _usesFallbackLongPressMode {
    final button = _keyPair.buttons.firstOrNull;
    if (button == null || widget.trigger != ButtonTrigger.longPress || widget.steeringInput != null) {
      return false;
    }
    return widget.device.supportsLongPress == false;
  }

  @override
  void initState() {
    super.initState();
    _keyPair = widget.keyPair;
    _keyPair.trigger = widget.trigger;
    _actionSubscription = core.connection.actionStream.listen((data) async {
      if (!mounted) {
        return;
      }
      // Embedded, the pane picks the pressed button and rebuilds this.
      if (widget.embedded) return;
      // A steering input "presses" whenever the bars move; that is not the
      // rider picking another button to edit.
      if (widget.steeringInput != null) return;
      if (data is ButtonNotification && data.buttonsClicked.length == 1) {
        final clickedButton = data.buttonsClicked.first;
        final keyPair = widget.keymap.getOrCreateKeyPair(clickedButton, trigger: widget.trigger);
        setState(() {
          _keyPair = keyPair;
        });
        _triggerBump();
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _actionSubscription.cancel();
    super.dispose();
  }

  /// Whether this build already put the hold warning under its action.
  bool _holdWarningPlaced = false;

  /// The [HoldActionWarning] under the card for [action] when it is the
  /// picked one and only works while held, but this is a click.
  List<Widget> _holdWarningAfter(InGameAction action, {required bool isActive}) {
    if (!isActive ||
        _holdWarningPlaced ||
        !_keyPair.holdActionOnClick ||
        displayedControllerAction(_keyPair.inGameAction) != action) {
      return const [];
    }
    _holdWarningPlaced = true;
    return [_holdWarning()];
  }

  /// The way forward from a "turn on … first" message: the page that does it.
  Widget _openConnectionSettingsButton() => Button.outline(
    onPressed: () async {
      await context.push(const TrainerConnectionSettingsPage());
      if (mounted) setState(() {});
    },
    child: Text(context.i18n.openConnectionSettings),
  );

  /// The drawer's head for a steering direction: its arrow and its name.
  Widget _steeringHead(({IconData icon, String label}) steering) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      spacing: 12,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: cs.muted, shape: BoxShape.circle),
          child: Icon(steering.icon, size: 22, color: cs.foreground),
        ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(steering.label).base.semiBold,
          ),
        ),
      ],
    );
  }

  /// Sets how many gears one press of the chosen Shift Up/Down moves, so a
  /// rider can go through the cassette two (or more) at a time. One is stored
  /// as no value, like before the choice existed.
  void _setGears(int gears) {
    _keyPair.inGameActionValue = gears == 1 ? null : gears;
    widget.onUpdate();
    setState(() {});
  }

  /// [card], the chosen Shift Up/Down, with its gears-per-press choice right
  /// under it: one tile, so the choice reads as the card's, not as another
  /// action.
  Widget _withGearsPerPress(Widget card) => Builder(
    builder: (context) => AttachedBelow(
      top: card,
      bottom: _gearsPerPressSegment(),
      color: Theme.of(context).colorScheme.muted,
    ),
  );

  /// How many gears one press moves: `1× 2× 3× 4×  per press`, the chosen one
  /// lifted on a tile, in the chips' own shape and fill.
  Widget _gearsPerPressSegment() => Builder(
    builder: (context) {
      final cs = Theme.of(context).colorScheme;
      final selected = _keyPair.gearsPerPress;
      return Semantics(
        label: context.i18n.gearsPerPress,
        container: true,
        child: Container(
          height: 40,
          padding: const EdgeInsets.all(3),
          // Its fill comes from [AttachedBelow], which shapes it to the card.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final g in KeyPair.gearsPerPressOptions)
                Semantics(
                  selected: g == selected,
                  button: true,
                  child: Button.ghost(
                    style: const ButtonStyle.ghost(density: ButtonDensity.compact)
                        .withBackgroundColor(
                          color: g == selected ? cs.background : const Color(0x00000000),
                          hoverColor: g == selected ? cs.background : cs.foreground.withValues(alpha: 0.05),
                        )
                        .withBorderRadius(
                          borderRadius: BorderRadius.circular(9),
                          hoverBorderRadius: BorderRadius.circular(9),
                        ),
                    onPressed: () => _setGears(g),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '$g×',
                        style: TextStyle(color: g == selected ? bkAccentText(context) : cs.mutedForeground),
                      ).small.semiBold,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 6, right: 8),
                child: Text(context.i18n.perPress).small.muted,
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _holdWarning() => HoldActionWarning(
    action: _keyPair.inGameAction!,
    onAssignToLongPress: _moveToLongPress,
  );

  Future<void> _moveToLongPress() async {
    final moved = await moveHoldActionToLongPress(
      context,
      keymap: widget.keymap,
      button: _keyPair.buttons.first,
      from: widget.trigger,
    );
    if (!mounted || moved == null) return;
    widget.onUpdate();
    if (widget.onMovedToLongPress != null) {
      widget.onMovedToLongPress!();
    } else if (!widget.embedded) {
      closeDrawer(context);
    }
  }

  // Embedded, the controller page around it is the screen; in its drawer,
  // the button being edited is.
  @override
  Widget build(BuildContext context) => widget.embedded
      ? _buildPage(context)
      : AssistantScreen(
          screen: _assistantScreen,
          child: Builder(builder: _buildPage),
        );

  /// What the assistant gets from this drawer: the button, the trigger, what
  /// it does now and for which trainer app, and the warnings it shows.
  AssistantScreenContext _assistantScreen(BuildContext context) {
    final trainerApp = core.settings.getTrainerApp();
    final noMethod = core.logic.hasNoConnectionMethod && !_keyPair.runsInSelfHostedBikeControl;
    return AssistantScreenContext(
      id: AssistantScreenId.buttonEdit,
      name: widget.steeringInput?.label ?? _keyPair.buttons.firstOrNull?.displayName ?? widget.device.toString(),
      details: [
        'Controller: ${widget.device}',
        if (widget.steeringInput == null) 'Trigger: ${widget.trigger.name}',
        _keyPair.hasNoAction ? 'No action assigned' : 'Action: ${_keyPair.actionLabel}',
        trainerApp == null ? 'No trainer app picked' : 'Keymap: ${shownKeymapName(trainerApp.name)}',
        if (noMethod)
          'Warning shown: no connection method switched on'
        else if (_keyPair.waitsForConnectionMethod)
          'Warning shown: the action waits for a connection method',
        if (_usesFallbackLongPressMode) 'Long press emulated: the controller has no long press of its own',
      ],
    );
  }

  Widget _buildPage(BuildContext context) {
    _holdWarningPlaced = false;
    final showsCurrent = !widget.embedded && !_keyPair.hasNoAction && _keyPair.actionLabel.trim().isNotEmpty;
    // The drawer's fixed head: spacer, button row, trigger line, current line.
    final headLength = widget.embedded ? 0 : 2 + (widget.steeringInput == null ? 1 : 0) + (showsCurrent ? 1 : 0);
    final children = <Widget>[
      // The drawer's own head; embedded, the pane around it names
      // the button and trigger.
      // A sheet's drag handle already spaces the head from the top.
      if (!widget.embedded) SizedBox(height: useActionPickerSheet(context) ? 0 : 16),
      if (!widget.embedded)
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 8,
          children: [
            if (widget.steeringInput case final steering?)
              Expanded(child: _steeringHead(steering))
            else
              Row(
                children: [
                  TweenAnimationBuilder<double>(
                    // One-shot entrance: button pops in from 70% on drawer open.
                    // No reverse — `tween.begin` is only consulted on first build.
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutBack,
                    builder: (context, t, child) => Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Transform.scale(scale: 0.7 + 0.3 * t, child: child),
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.easeOut,
                      width: baseHeight,
                      height: baseHeight,
                      padding: EdgeInsets.all(_bumped ? 0 : 6.0),
                      constraints: BoxConstraints(maxWidth: 120),
                      child: ButtonWidget(button: _keyPair.buttons.first),
                    ),
                  ),
                  Text(_keyPair.buttons.first.displayName).small,
                ],
              ),
            if (widget.steeringInput == null) Expanded(child: SizedBox()),
            const AssistantButton(),
            BkIconButton.ghost(
              icon: Icon(LucideIcons.x),
              label: context.i18n.close,
              onPressed: () {
                closeDrawer(context);
              },
            ),
          ],
        ),
      if (!widget.embedded && widget.steeringInput == null)
        Text(context.i18n.editingTrigger(widget.trigger.title)).xSmall.muted,
      if (showsCurrent) Text(context.i18n.currentActionNow(_keyPair.actionLabel)).small.semiBold,
      if (_usesFallbackLongPressMode)
        Warning(
          important: false,
          children: [
            Text(
              context.i18n.longPressFallbackHint,
            ).small,
          ],
        ),

      // Self-hosted trainer actions run in BikeControl itself, so no
      // connection method is needed for them.
      if (core.logic.hasNoConnectionMethod && !_keyPair.runsInSelfHostedBikeControl)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 300),
          child: Warning(
            children: [
              Text(AppLocalizations.of(context).pleaseSelectAConnectionMethodFirst),
              _openConnectionSettingsButton(),
            ],
          ),
        )
      else if (_keyPair.waitsForConnectionMethod)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 300),
          child: Warning(
            important: false,
            children: [
              Text(AppLocalizations.of(context).actionWaitsForConnectionMethod),
              _openConnectionSettingsButton(),
            ],
          ),
        ),
      if (widget.trigger == ButtonTrigger.longPress && widget.steeringInput == null)
        Builder(
          builder: (context) {
            final singleClickPair = widget.keymap.getKeyPair(
              _keyPair.buttons.first,
              trigger: ButtonTrigger.singleClick,
            );
            final singleClickLabel = singleClickPair != null && !singleClickPair.hasNoAction
                ? singleClickPair.toString()
                : null;
            return SelectableCard(
              icon: LucideIcons.repeat,
              title: Text(context.i18n.repeatSingleClick),
              isProOnly: true,
              isActive: _keyPair.hasNoAction,
              value: _keyPair.hasNoAction ? singleClickLabel : null,
              onPressed: () {
                if (!_keyPair.hasNoAction) {
                  _keyPair.physicalKey = null;
                  _keyPair.logicalKey = null;
                  _keyPair.modifiers = [];
                  _keyPair.touchPosition = Offset.zero;
                  _keyPair.inGameAction = null;
                  _keyPair.inGameActionValue = null;
                  _keyPair.androidAction = null;
                  _keyPair.androidIntentAction = null;
                  _keyPair.command = null;
                  _keyPair.screenshotPath = null;
                  setState(() {});
                  widget.onUpdate();
                }
              },
            );
          },
        ),
      ..._buildTrainerAndAppActions(),

      if (core.logic.showLocalRemoteOptions || !kIsWeb) _thisDeviceBand(),

      if (core.logic.showLocalRemoteOptions) ...[
        ColoredTitle(text: context.i18n.localRemoteSetting, icon: LucideIcons.monitorSmartphone),

        if (core.logic.showLocalKeyboardCard)
          Builder(
            builder: (context) {
              return SelectableCard(
                icon: LucideIcons.keyboard,
                title: Text(context.i18n.simulateKeyboardShortcut),
                isActive:
                    _keyPair.physicalKey != null &&
                    !_keyPair.isSpecialKey &&
                    _keyPair.myWhooshEmote == null &&
                    (core.settings.getLocalEnabled() || core.settings.getRemoteKeyboardControlEnabled()),
                value: _keyPair.label,
                onPressed: () async {
                  await _showModeDropdown(context, SupportedMode.keyboard);
                },
              );
            },
          ),
        if (core.logic.showLocalTouchCard)
          _WideTile(
            child: Builder(
              builder: (context) {
                return SelectableCard(
                  title: Text(context.i18n.simulateTouch),
                  icon: core.actionHandler is AndroidActions ? LucideIcons.pointer : LucideIcons.mouse,
                  isActive:
                      ((core.actionHandler is AndroidActions || _keyPair.physicalKey == null) &&
                          _keyPair.touchPosition != Offset.zero) &&
                      (core.settings.getLocalEnabled() || core.settings.getRemoteControlEnabled()),
                  value: _keyPair.label,
                  trailing: BkIconButton.secondary(
                    icon: Icon(LucideIcons.monitorPlay),
                    label: context.i18n.instructionVideo,
                    onPressed: () {
                      launchUrlString('https://youtube.com/shorts/SvLOQqu2Dqg?feature=share');
                    },
                  ),
                  onPressed: () async {
                    await _showModeDropdown(context, SupportedMode.touch);
                  },
                );
              },
            ),
          ),

        if (core.actionHandler.supportedModes.contains(SupportedMode.media))
          _WideTile(
            child: Builder(
              builder: (context) => SelectableCard(
                icon: LucideIcons.music,
                isActive: _keyPair.isSpecialKey && core.settings.getLocalEnabled(),
                title: Text(context.i18n.simulateMediaKey),
                value: _keyPair.label,
                trailing: BkIconButton.secondary(
                  icon: Icon(LucideIcons.monitorPlay),
                  label: context.i18n.instructionVideo,
                  onPressed: () {
                    launchUrlString('https://youtube.com/shorts/ClY1eTnmAv0?feature=share');
                  },
                ),
                onPressed: () async {
                  if (!core.settings.getLocalEnabled()) {
                    final enabled = await _promptEnableLocal(context);
                    if (!enabled || !context.mounted) return;
                  }
                  showDropdown(
                    context: context,
                    builder: (c) => DropdownMenu(
                      children: [
                        MenuButton(
                          leading: Icon(LucideIcons.play),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.mediaPlayPause;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                          child: _buildProMenuItemLabel(
                            context.i18n.playPause,
                            isAllowedForOldPurchases: true,
                          ),
                        ),
                        MenuButton(
                          leading: Icon(LucideIcons.square),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.mediaStop;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                          child: _buildProMenuItemLabel(context.i18n.stop, isAllowedForOldPurchases: true),
                        ),
                        MenuButton(
                          leading: Icon(LucideIcons.skipBack),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.mediaTrackPrevious;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                          child: _buildProMenuItemLabel(
                            context.i18n.previous,
                            isAllowedForOldPurchases: true,
                          ),
                        ),
                        MenuButton(
                          leading: Icon(LucideIcons.skipForward),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.mediaTrackNext;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                          child: _buildProMenuItemLabel(context.i18n.next, isAllowedForOldPurchases: true),
                        ),
                        MenuButton(
                          leading: Icon(LucideIcons.volume2),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.audioVolumeUp;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                          child: _buildProMenuItemLabel(
                            context.i18n.volumeUp,
                            isAllowedForOldPurchases: true,
                          ),
                        ),
                        MenuButton(
                          leading: Icon(LucideIcons.volume1),
                          child: _buildProMenuItemLabel(
                            context.i18n.volumeDown,
                            isAllowedForOldPurchases: true,
                          ),
                          onPressed: (c) async {
                            if (!await IAPManager.instance.ensureProForFeature(
                              context,
                              isAllowedForOldPurchases: true,
                            )) {
                              return;
                            }
                            _keyPair.physicalKey = PhysicalKeyboardKey.audioVolumeDown;
                            _keyPair.inGameAction = null;
                            _keyPair.inGameActionValue = null;
                            _keyPair.touchPosition = Offset.zero;
                            _keyPair.logicalKey = null;
                            _keyPair.androidAction = null;
                            _keyPair.androidIntentAction = null;
                            _keyPair.command = null;
                            _keyPair.screenshotPath = null;

                            if (mounted) setState(() {});
                            widget.onUpdate();
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        if (core.logic.showAppSwitch)
          Builder(
            builder: (context) => SelectableCard(
              icon: InGameAction.switchApp.icon,
              title: Text(context.i18n.actionSwitchApp),
              subtitle: Text(context.i18n.switchAppDescription),
              isActive: _keyPair.inGameAction == InGameAction.switchApp && core.settings.getLocalEnabled(),
              onPressed: () async {
                if (!core.settings.getLocalEnabled()) {
                  final enabled = await _promptEnableLocal(context);
                  if (!enabled || !context.mounted) return;
                }
                _keyPair.inGameAction = InGameAction.switchApp;
                _keyPair.inGameActionValue = null;
                _keyPair.physicalKey = null;
                _keyPair.logicalKey = null;
                _keyPair.modifiers = [];
                _keyPair.touchPosition = Offset.zero;
                _keyPair.androidAction = null;
                _keyPair.androidIntentAction = null;
                _keyPair.command = null;
                _keyPair.screenshotPath = null;
                if (mounted) setState(() {});
                widget.onUpdate();
              },
            ),
          ),
        if (core.logic.showLocalControl && core.actionHandler is AndroidActions)
          Builder(
            builder: (context) => SelectableCard(
              icon: LucideIcons.gamepad2,
              isActive:
                  _keyPair.androidAction != null &&
                  _keyPair.androidAction != AndroidSystemAction.assistant &&
                  core.settings.getLocalEnabled(),
              title: Text(AppLocalizations.of(context).androidSystemAction),
              value: _keyPair.androidAction != AndroidSystemAction.assistant ? _keyPair.androidAction?.title : null,
              trailing: BkIconButton.secondary(
                icon: Icon(LucideIcons.monitorPlay),
                label: context.i18n.instructionVideo,
                onPressed: () {
                  launchUrlString('https://youtube.com/shorts/zqD5ARGIVmE?feature=share');
                },
              ),
              onPressed: () async {
                if (!core.settings.getLocalEnabled()) {
                  final enabled = await _promptEnableLocal(context);
                  if (!enabled || !context.mounted) return;
                }
                showDropdown(
                  context: context,
                  builder: (c) => DropdownMenu(
                    children: AndroidSystemAction.values
                        .where((action) => action != AndroidSystemAction.assistant)
                        .map(
                          (action) => MenuButton(
                            leading: Icon(action.icon),
                            onPressed: (_) async {
                              if (!await IAPManager.instance.ensureProForFeature(context)) {
                                return;
                              }
                              _keyPair.androidAction = action;
                              _keyPair.androidIntentAction = null;
                              _keyPair.physicalKey = null;
                              _keyPair.logicalKey = null;
                              _keyPair.modifiers = [];
                              _keyPair.touchPosition = Offset.zero;
                              _keyPair.inGameAction = null;
                              _keyPair.inGameActionValue = null;
                              _keyPair.command = null;
                              _keyPair.screenshotPath = null;
                              if (mounted) setState(() {});
                              widget.onUpdate();
                            },
                            child: _buildProMenuItemLabel(action.title),
                          ),
                        )
                        .toList(),
                  ),
                );
              },
            ),
          ),
      ],

      if (defaultTargetPlatform == TargetPlatform.android) ...[
        Builder(
          builder: (context) => SelectableCard(
            icon: LucideIcons.sparkles,
            isActive: _keyPair.androidAction == AndroidSystemAction.assistant && core.settings.getLocalEnabled(),
            title: Text(AndroidSystemAction.assistant.title),
            value: _keyPair.androidAction == AndroidSystemAction.assistant ? _keyPair.androidAction?.title : null,
            isProOnly: true,
            onPressed: () {
              _keyPair.androidAction = AndroidSystemAction.assistant;
              _keyPair.androidIntentAction = null;
              _keyPair.physicalKey = null;
              _keyPair.logicalKey = null;
              _keyPair.modifiers = [];
              _keyPair.touchPosition = Offset.zero;
              _keyPair.inGameAction = null;
              _keyPair.inGameActionValue = null;
              _keyPair.command = null;
              _keyPair.screenshotPath = null;
              setState(() {});
              widget.onUpdate();
            },
          ),
        ),
        _WideTile(
          child: Builder(
            builder: (context) => SelectableCard(
              icon: LucideIcons.cast,
              isProOnly: true,
              isActive: _keyPair.androidIntentAction?.trim().isNotEmpty == true,
              title: Text(context.i18n.broadcastIntent),
              subtitle: Text(context.i18n.broadcastIntentDesc).xSmall.muted,
              value: _keyPair.fullAndroidIntentAction,
              onPressed: () async {
                await _showCustomIntentDialog(context);
              },
            ),
          ),
        ),
      ],

      if (!kIsWeb) ...[
        ColoredTitle(text: context.i18n.otherActions, icon: LucideIcons.ellipsis),
        if (HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isLinux || HostPlatform.isIOS) ...[
          SelectableCard(
            isProOnly: true,
            title: Text(
              HostPlatform.isMacOS || HostPlatform.isIOS ? context.i18n.launchShortcut : context.i18n.runCommand,
            ),
            icon: HostPlatform.isMacOS || HostPlatform.isIOS ? LucideIcons.rocket : LucideIcons.terminal,
            isActive: _keyPair.command?.trim().isNotEmpty == true,
            value: _keyPair.command,
            onPressed: () async {
              await _showCommandDialog(context);
            },
          ),
          if (HostPlatform.isMacOS || HostPlatform.isWindows)
            SelectableCard(
              isProOnly: true,
              title: Text(context.i18n.takeScreenshot),
              icon: LucideIcons.image,
              isActive: _keyPair.screenshotPath?.trim().isNotEmpty == true,
              value: _keyPair.screenshotPath,
              onPressed: () async {
                await _showScreenshotDialog();
              },
            ),
        ],
        SelectableCard(
          icon: LucideIcons.video,
          isProOnly: true,
          title: Text(context.i18n.actionScreenRecording),
          isActive: _keyPair.inGameAction == InGameAction.screenRecording,
          onPressed: () {
            _keyPair.inGameAction = InGameAction.screenRecording;
            _keyPair.inGameActionValue = null;
            _keyPair.physicalKey = null;
            _keyPair.logicalKey = null;
            _keyPair.modifiers = [];
            _keyPair.touchPosition = Offset.zero;
            _keyPair.androidAction = null;
            _keyPair.androidIntentAction = null;
            _keyPair.command = null;
            _keyPair.screenshotPath = null;
            setState(() {});
            widget.onUpdate();
          },
        ),
        if (core.settings.getPhoneSteeringEnabled())
          SelectableCard(
            icon: LucideIcons.wrench,
            title: Text(context.i18n.actionCalibratePhoneSteering),
            isActive: _keyPair.inGameAction == InGameAction.calibratePhoneSteering,
            onPressed: () {
              _keyPair.inGameAction = InGameAction.calibratePhoneSteering;
              _keyPair.inGameActionValue = null;
              _keyPair.physicalKey = null;
              _keyPair.logicalKey = null;
              _keyPair.modifiers = [];
              _keyPair.touchPosition = Offset.zero;
              _keyPair.androidAction = null;
              _keyPair.androidIntentAction = null;
              _keyPair.command = null;
              _keyPair.screenshotPath = null;
              setState(() {});
              widget.onUpdate();
            },
          ),
      ],

      if (core.connection.accessories.isNotEmpty) ...[
        _accessoryBand(),
        Builder(
          builder: (context) => SelectableCard(
            icon: LucideIcons.wind,
            title: Text(context.i18n.kickrHeadwind),
            isActive:
                _keyPair.inGameAction != null &&
                (_keyPair.inGameAction == InGameAction.headwindSpeed ||
                    _keyPair.inGameAction == InGameAction.headwindSpeedInc ||
                    _keyPair.inGameAction == InGameAction.headwindSpeedDec ||
                    _keyPair.inGameAction == InGameAction.headwindSpeedCyclicInc ||
                    _keyPair.inGameAction == InGameAction.headwindSpeedCyclicDec ||
                    _keyPair.inGameAction == InGameAction.headwindHeartRateMode),
            value: _keyPair.inGameAction == InGameAction.headwindSpeed && _keyPair.inGameActionValue != null
                ? context.i18n.setHeadwindSpeedTo(_keyPair.inGameActionValue!)
                : _keyPair.inGameAction?.title,
            onPressed: () {
              showDropdown(
                context: context,
                builder: (c) => DropdownMenu(
                  children: [
                    MenuButton(
                      subMenu: [0, 25, 50, 75, 100]
                          .map(
                            (value) => MenuButton(
                              child: Text(context.i18n.setHeadwindSpeedTo(value)),
                              onPressed: (_) {
                                _keyPair.inGameAction = InGameAction.headwindSpeed;
                                _keyPair.inGameActionValue = value;
                                _keyPair.androidAction = null;
                                _keyPair.androidIntentAction = null;
                                _keyPair.command = null;
                                _keyPair.screenshotPath = null;
                                widget.onUpdate();
                                setState(() {});
                              },
                            ),
                          )
                          .toList(),
                      child: Text(context.i18n.setSpeed),
                    ),
                    MenuButton(
                      child: Text(context.i18n.increaseSpeed),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.headwindSpeedInc;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.decreaseSpeed),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.headwindSpeedDec;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.increaseSpeedCyclic),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.headwindSpeedCyclicInc;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.decreaseSpeedCyclic),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.headwindSpeedCyclicDec;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.setHeartRateMode),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.headwindHeartRateMode;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],

      if (core.connection.inclineDevices.isNotEmpty) ...[
        if (core.connection.accessories.isEmpty) _accessoryBand(),
        Builder(
          builder: (context) => SelectableCard(
            icon: LucideIcons.mountain,
            title: Text(context.i18n.inclineActions),
            isActive:
                _keyPair.inGameAction != null &&
                [
                  InGameAction.inclineIncrease,
                  InGameAction.inclineDecrease,
                  InGameAction.inclineZero,
                  InGameAction.inclineAutoMode,
                ].contains(_keyPair.inGameAction),
            value: _keyPair.inGameAction?.title,
            onPressed: () {
              showDropdown(
                context: context,
                builder: (c) => DropdownMenu(
                  children: [
                    MenuButton(
                      child: Text(context.i18n.actionInclineIncrease),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.inclineIncrease;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.actionInclineDecrease),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.inclineDecrease;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.actionInclineZero),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.inclineZero;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                    MenuButton(
                      child: Text(context.i18n.actionInclineAutoMode),
                      onPressed: (_) {
                        _keyPair.inGameAction = InGameAction.inclineAutoMode;
                        _keyPair.inGameActionValue = null;
                        _keyPair.androidAction = null;
                        _keyPair.androidIntentAction = null;
                        _keyPair.command = null;
                        _keyPair.screenshotPath = null;
                        widget.onUpdate();
                        setState(() {});
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],

      SizedBox(height: 8),
      DestructiveButton(
        onPressed: () {
          _keyPair.physicalKey = null;
          _keyPair.logicalKey = null;
          _keyPair.modifiers = [];
          _keyPair.touchPosition = Offset.zero;
          _keyPair.inGameAction = null;
          _keyPair.inGameActionValue = null;
          _keyPair.androidAction = null;
          _keyPair.androidIntentAction = null;
          _keyPair.command = null;
          _keyPair.screenshotPath = null;
          widget.onUpdate();
          setState(() {});
        },
        child: Text(context.i18n.unassignAction),
      ),
      SizedBox(height: 16),
    ];
    // The picked action's card isn't listed (its connection is off): say it
    // under the head instead.
    if (!_holdWarningPlaced && _keyPair.holdActionOnClick) {
      children.insert(headLength, _holdWarning());
    }
    if (widget.embedded) {
      return _EmbeddedPicker(children: children);
    }
    // The head stays put; the grouped actions scroll under it.
    final head = children.take(headLength).toList();
    final body = children.skip(headLength).toList();
    final size = MediaQuery.sizeOf(context);
    final asSheet = useActionPickerSheet(context);
    return SizedBox(
      width: asSheet ? double.infinity : (size.width - 48).clamp(280.0, 440.0),
      height: asSheet ? size.height * 0.85 : null,
      child: Padding(
        padding: asSheet ? const EdgeInsets.symmetric(horizontal: 16) : const EdgeInsets.only(right: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            ...head,
            Flexible(
              child: Scrollbar(
                controller: _scrollController,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: EdgeInsets.only(
                    top: 8,
                    right: asSheet ? 0 : 14,
                    bottom: 16 + (asSheet ? MediaQuery.paddingOf(context).bottom : 0),
                  ),
                  child: _EmbeddedPicker(children: body),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _myWhooshLinkListed =>
      core.logic.showMyWhooshLink && (HostPlatform.isIOS || core.settings.getMyWhooshLinkEnabled());

  bool get _zwiftEmulatorListed => core.logic.showZwiftBleEmulator || core.logic.showZwiftMsdnEmulator;

  bool get _zwiftEmulatorEnabled =>
      core.settings.getZwiftBleEmulatorEnabled() || core.settings.getZwiftMdnsEmulatorEnabled();

  /// A connection whose actions would be listed if it were on: say how to turn
  /// it on, under its name, instead of its actions.
  List<Widget> _buildConnectionHints() {
    return [
      if (_myWhooshLinkListed && !core.settings.getMyWhooshLinkEnabled()) ...[
        ColoredTitle(text: context.i18n.myWhooshDirectConnectAction, icon: LucideIcons.plug),
        Warning(
          important: false,
          children: [
            Text(AppLocalizations.of(context).enableMywhooshLinkInTheConnectionSettingsFirst),
            _openConnectionSettingsButton(),
          ],
        ),
      ],
      if (_zwiftEmulatorListed && !_zwiftEmulatorEnabled) ...[
        ColoredTitle(
          text: context.i18n.trainerAppAction(core.settings.getTrainerApp()?.name ?? 'Zwift'),
          icon: LucideIcons.plug,
        ),
        Warning(
          important: false,
          children: [
            Text(AppLocalizations.of(context).enableItInTheConnectionSettingsFirst),
          ],
        ),
      ],
    ];
  }

  /// Every in-game action the current connections offer, split by where it
  /// goes: the smart trainer first, then the trainer app, each under its own
  /// [ActionDestinationBand] and sorted inside by what it is for
  /// ([ActionGroup]). An action both offer (shifting via the trainer and via
  /// the app) is one card, under the trainer: that's where the shift happens.
  List<Widget> _buildTrainerAndAppActions() {
    // A known trainer counts even while it's off: buttons are often set up
    // before the ride, and the action runs once the trainer is back.
    final trainerKnown = core.connection.proxyDevices.isNotEmpty || core.connection.rememberedTrainer != null;
    final trainerDirect = trainerKnown || core.settings.getTrainerApp() is BikeControl
        ? trainerActions.where((a) => a != InGameAction.ergSetTargetPct).toList()
        : const <InGameAction>[];
    final whoosh = _myWhooshLinkListed && core.settings.getMyWhooshLinkEnabled()
        ? core.whooshLink.supportedActions
        : const <InGameAction>[];
    final zwift = _zwiftEmulatorListed && _zwiftEmulatorEnabled
        ? appControllerActions(core.zwiftEmulator.supportedActions)
        : const <InGameAction>[];
    // MyWhoosh on another device over Bluetooth, BikeControl as its BC2 shifter.
    final bc2 = core.logic.isBc2BleEnabled ? core.bc2BluetoothEmulator.supportedActions : const <InGameAction>[];
    final obpButtons = core.logic.showObpActions
        ? core.logic.obpSupportedButtons
              .where((b) => b.action != null && !(core.settings.getTrainerApp()?.ignoresObpAction(b.action!) ?? false))
              // Look Around is a value: only an input with analog travel (a
              // Zwift paddle) can carry it, a plain button has none to send.
              .where(
                (b) =>
                    b.action != InGameAction.lookAround ||
                    (_keyPair.buttons.isNotEmpty && _keyPair.buttons.every(carriesLookAround)),
              )
              .toList()
        : const <ControllerButton>[];
    // MyWhoosh's own buttons, which BikeControl presses on its screen.
    final onScreen = core.logic.showScreenActions ? ScreenActions.offeredActions.toList() : const <InGameAction>[];
    final emoteConnected = [
      ...whoosh,
      ...zwift,
      ...bc2,
      ...obpButtons.map((b) => b.action!),
    ].contains(InGameAction.emote);
    final emotes = _myWhooshEmotes(connected: emoteConnected);
    Widget card(InGameAction action) {
      // MyWhoosh's menus react to these on its screen only, so that comes
      // before a connection that has them too.
      if (onScreen.contains(action) && ScreenActions.offeredMenuActions.contains(action)) {
        return _screenAction(
          action,
          elsewhere: [whoosh, zwift, bc2].any((s) => s.contains(action)),
        );
      }
      for (final source in [trainerDirect, whoosh, zwift, bc2]) {
        if (source.contains(action)) return _trainerConnectionAction(action, source);
      }
      final button = obpButtons.where((b) => b.action == action).firstOrNull;
      if (button == null) return _screenAction(action);
      return _obpControllerButtonAction(button, action);
    }

    List<Widget> grouped(Iterable<InGameAction> actions) => [
      for (final (:group, :actions) in groupActions(actions)) ...[
        ActionGroupTitle(group: group),
        for (final action in actions)
          if (action == InGameAction.emote && emotes.isNotEmpty)
            for (final emote in emotes) _emoteAction(emote, connected: emoteConnected)
          else ...[
            _keyPair.isShift && _keyPair.inGameAction == action ? _withGearsPerPress(card(action)) : card(action),
            ..._holdWarningAfter(action, isActive: displayedControllerAction(_keyPair.inGameAction) == action),
          ],
        if (onScreen.isNotEmpty && actions.any(ScreenActions.offeredMenuActions.contains))
          _groupNote(
            LucideIcons.scanEye,
            [
              context.i18n.screenActionsMenuHint(
                InGameAction.up.title,
                InGameAction.down.title,
                InGameAction.select.title,
              ),
              if (core.logic.screenActionsEnabled)
                widget.device is ZwiftClickV2RightSide
                    ? context.i18n.screenActionsRightClickHint
                    : context.i18n.screenActionsDpadHint,
            ].join(' '),
          ),
      ],
    ];

    final appActions = [
      ...whoosh,
      ...zwift,
      ...bc2,
      ...obpButtons.map((b) => b.action!),
      ...onScreen,
      if (emotes.isNotEmpty) InGameAction.emote,
    ].where((a) => !trainerDirect.contains(a)).toList();
    final hints = _buildConnectionHints();
    final app = core.settings.getTrainerApp();
    final proxies = core.connection.proxyDevices;
    final trainerName =
        (proxies.where((e) => e.isConnected).firstOrNull ?? proxies.firstOrNull)?.name ??
        core.connection.rememberedTrainer?.name;
    final current = displayedControllerAction(_keyPair.inGameAction);
    return [
      if (trainerDirect.isNotEmpty) ...[
        ActionDestinationBand(
          destination: ActionDestination.trainer,
          icon: LucideIcons.zap,
          eyebrow: trainerName == null ? null : context.i18n.actionDestinationTrainer,
          title: trainerName ?? context.i18n.actionDestinationTrainer,
          holdsCurrentAction: trainerDirect.contains(current),
        ),
        ...grouped(trainerDirect),
      ],
      if (appActions.isNotEmpty || hints.isNotEmpty || core.logic.lacksScreenActions) ...[
        ActionDestinationBand(
          destination: ActionDestination.trainerApp,
          mark: app == null
              ? null
              : TrainerAppMark(
                  name: app.name,
                  logoAsset: app.logoAsset,
                  logoSvg: app.logoSvg,
                  logoUrl: app.logoUrl,
                  size: ActionDestinationBand.markSize,
                ),
          icon: app == null ? LucideIcons.monitorPlay : null,
          eyebrow: app == null ? null : context.i18n.actionDestinationApp,
          title: app?.name ?? context.i18n.actionDestinationApp,
          holdsCurrentAction: current != null && appActions.contains(current),
        ),
        ...hints,
        ...grouped(appActions),
        if (core.logic.lacksScreenActions) _groupNote(LucideIcons.sparkles, context.i18n.moreActionsSoon),
      ],
    ];
  }

  /// The band over the actions that run on this phone or computer itself:
  /// keys, taps, media keys, shortcuts.
  Widget _thisDeviceBand() => ActionDestinationBand(
    destination: ActionDestination.thisDevice,
    icon: HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isLinux
        ? LucideIcons.monitor
        : LucideIcons.smartphone,
    title: context.i18n.actionDestinationDevice,
    holdsCurrentAction: _keyPairRunsOnThisDevice,
  );

  /// The button's action is a key, tap, media key, shortcut, command,
  /// screenshot or system action on this phone or computer.
  bool get _keyPairRunsOnThisDevice =>
      (_keyPair.physicalKey != null && _keyPair.myWhooshEmote == null) ||
      _keyPair.touchPosition != Offset.zero ||
      _keyPair.androidAction != null ||
      _keyPair.androidIntentAction != null ||
      _keyPair.command?.trim().isNotEmpty == true ||
      _keyPair.screenshotPath?.trim().isNotEmpty == true ||
      _keyPair.inGameAction == InGameAction.screenRecording ||
      _keyPair.inGameAction == InGameAction.switchApp;

  /// The band over a connected fan's or incline device's actions.
  Widget _accessoryBand() => ActionDestinationBand(
    destination: ActionDestination.accessory,
    icon: LucideIcons.wind,
    title: context.i18n.accessoryActions,
    holdsCurrentAction: switch (_keyPair.inGameAction) {
      InGameAction.headwindSpeed ||
      InGameAction.headwindSpeedInc ||
      InGameAction.headwindSpeedDec ||
      InGameAction.headwindSpeedCyclicInc ||
      InGameAction.headwindSpeedCyclicDec ||
      InGameAction.headwindHeartRateMode ||
      InGameAction.inclineIncrease ||
      InGameAction.inclineDecrease ||
      InGameAction.inclineZero ||
      InGameAction.inclineAutoMode => true,
      _ => false,
    },
  );

  /// Once under a group: what the rider should know about its cards.
  Widget _groupNote(IconData icon, String text) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      spacing: 6,
      children: [
        Icon(icon, size: 12, color: cs.mutedForeground),
        Expanded(child: Text(text).xSmall.muted),
      ],
    );
  }

  /// What Zwift does with a Ride control BikeControl only names by its place.
  String? _zwiftHint(InGameAction action) {
    if (core.settings.getTrainerApp() is! Zwift) return null;
    final l = context.i18n;
    return switch (action) {
      InGameAction.leftDropButton || InGameAction.rightDropButton => l.zwiftDropButtonHint,
      InGameAction.leftShiftButton2 => l.zwiftLeftShiftButton2Hint,
      InGameAction.rightShiftButton2 => l.zwiftRightShiftButton2Hint,
      _ => null,
    };
  }

  /// MyWhoosh's emotes by name: each has a key, or is picked on its screen on
  /// Android. A connection that carries them takes the numbers the action knows.
  List<KeyPair> _myWhooshEmotes({required bool connected}) {
    final app = core.settings.getTrainerApp();
    if (app is! MyWhoosh) return const [];
    final onThisDevice = core.logic.showLocalKeyboardCard || core.logic.showEmotesOnScreen;
    return app.additionalKeyPairs
        .where(
          (kp) =>
              kp.inGameAction == InGameAction.emote &&
              (onThisDevice || (connected && InGameAction.emote.possibleValues!.contains(kp.inGameActionValue))),
        )
        .toList();
  }

  Widget _emoteAction(KeyPair emote, {required bool connected}) => Builder(
    builder: (context) => SelectableCard(
      title: Text(MyWhooshEmote.of(emote.inGameActionValue)!.label),
      isActive: _keyPair.inGameAction == InGameAction.emote && _keyPair.inGameActionValue == emote.inGameActionValue,
      onPressed: () async {
        final withKey = core.logic.showLocalKeyboardCard;
        final carried = connected && InGameAction.emote.possibleValues!.contains(emote.inGameActionValue);
        if (core.logic.showEmotesOnScreen) {
          if (!await enableScreenActions(context) && !carried) return;
        } else if (!connected &&
            !core.settings.getLocalEnabled() &&
            !core.settings.getRemoteKeyboardControlEnabled() &&
            !await _promptEnableLocal(context)) {
          return;
        }
        _keyPair.touchPosition = Offset.zero;
        _keyPair.physicalKey = withKey ? emote.physicalKey : null;
        _keyPair.logicalKey = withKey ? emote.logicalKey : null;
        _keyPair.modifiers = [];
        _keyPair.androidAction = null;
        _keyPair.androidIntentAction = null;
        _keyPair.command = null;
        _keyPair.screenshotPath = null;
        _keyPair.inGameAction = InGameAction.emote;
        _keyPair.inGameActionValue = emote.inGameActionValue;
        widget.onUpdate();
        if (mounted) setState(() {});
      },
    ),
  );

  /// Asks for whatever pressing on MyWhoosh's screen still needs when one is
  /// chosen. Without it an action that a connection carries [elsewhere] can
  /// still be picked.
  Widget _screenAction(InGameAction action, {bool elsewhere = false}) => Builder(
    builder: (context) => SelectableCard(
      icon: action.icon,
      title: Text(action.title),
      isActive: (elsewhere || core.logic.screenActionsEnabled) && _keyPair.inGameAction == action,
      onPressed: () async {
        if (!await enableScreenActions(context) && !elsewhere) return;
        _keyPair.touchPosition = Offset.zero;
        _keyPair.physicalKey = null;
        _keyPair.logicalKey = null;
        _keyPair.modifiers = [];
        _keyPair.androidAction = null;
        _keyPair.androidIntentAction = null;
        _keyPair.command = null;
        _keyPair.screenshotPath = null;
        _keyPair.inGameAction = action;
        _keyPair.inGameActionValue = null;
        widget.onUpdate();
        if (mounted) setState(() {});
      },
    ),
  );

  Widget _trainerConnectionAction(InGameAction action, List<InGameAction> supportedActions) {
    return Builder(
      builder: (context) {
        return SelectableCard(
          attachedBelow: _keyPair.isShift && _keyPair.inGameAction == action,
          icon: action.icon,
          title: Text(switch (action) {
            InGameAction.shiftUp => context.i18n.trainerActionGearUpErgUp,
            InGameAction.shiftDown => context.i18n.trainerActionGearDownErgDown,
            _ => action.title,
          }),
          subtitle:
              (action == InGameAction.ergSetTarget &&
                  displayedControllerAction(_keyPair.inGameAction) == action &&
                  _keyPair.inGameActionValue != null)
              ? Text(
                  '${_keyPair.inGameActionValue} ${_keyPair.inGameAction == InGameAction.ergSetTargetPct ? '%' : 'W'}',
                )
              : (action.possibleValues != null && action == _keyPair.inGameAction)
              ? Text(_keyPair.inGameActionValue!.toString())
              : _zwiftHint(action) != null
              ? Text(_zwiftHint(action)!)
              : RideControllerPress.caption(action) != null
              ? Text(RideControllerPress.caption(action)!)
              : null,
          isActive: displayedControllerAction(_keyPair.inGameAction) == action && supportedActions.contains(action),
          onPressed: () async {
            if (action == InGameAction.ergSetTarget) {
              final preset = await _promptErgTarget(context);
              if (preset == null || !mounted) return;
              _keyPair.touchPosition = Offset.zero;
              _keyPair.physicalKey = null;
              _keyPair.logicalKey = null;
              _keyPair.androidAction = null;
              _keyPair.androidIntentAction = null;
              _keyPair.command = null;
              _keyPair.screenshotPath = null;
              _keyPair.inGameAction = preset.percent ? InGameAction.ergSetTargetPct : action;
              _keyPair.inGameActionValue = preset.value;
              widget.onUpdate();
              setState(() {});
            } else if (action.possibleValues?.isNotEmpty == true) {
              showDropdown(
                context: context,
                builder: (c) => DropdownMenu(
                  children: action.possibleValues!.map(
                    (ingame) {
                      return MenuButton(
                        child: Text(ingame.toString()),
                        onPressed: (_) {
                          _keyPair.touchPosition = Offset.zero;
                          _keyPair.physicalKey = null;
                          _keyPair.logicalKey = null;
                          _keyPair.androidAction = null;
                          _keyPair.androidIntentAction = null;
                          _keyPair.command = null;
                          _keyPair.screenshotPath = null;
                          _keyPair.inGameAction = action;
                          _keyPair.inGameActionValue = ingame;
                          widget.onUpdate();
                          setState(() {});
                        },
                      );
                    },
                  ).toList(),
                ),
              );
            } else {
              _keyPair.touchPosition = Offset.zero;
              _keyPair.physicalKey = null;
              _keyPair.logicalKey = null;
              _keyPair.androidAction = null;
              _keyPair.androidIntentAction = null;
              _keyPair.command = null;
              _keyPair.screenshotPath = null;
              _keyPair.inGameAction = action;
              _keyPair.inGameActionValue = null;
              widget.onUpdate();
              setState(() {});
            }
          },
        );
      },
    );
  }

  Widget _obpControllerButtonAction(ControllerButton button, InGameAction action) {
    return Builder(
      builder: (context) {
        return SelectableCard(
          attachedBelow: _keyPair.isShift && _keyPair.inGameAction == action,
          icon: button.icon ?? action.icon,
          title: Text(action.title),
          subtitle: (action.possibleValues != null && action == _keyPair.inGameAction)
              ? Text(_keyPair.inGameActionValue!.toString())
              : action == InGameAction.lookAround
              ? Text(context.i18n.actionLookAroundHint)
              : action.alternativeTitle != null
              ? Text(action.alternativeTitle!)
              : null,
          isActive: _keyPair.inGameAction == action,
          onPressed: () {
            if (action.possibleValues?.isNotEmpty == true) {
              showDropdown(
                context: context,
                builder: (c) => DropdownMenu(
                  children: action.possibleValues!.map(
                    (ingame) {
                      return MenuButton(
                        child: Text(ingame.toString()),
                        onPressed: (_) {
                          _keyPair.touchPosition = Offset.zero;
                          _keyPair.physicalKey = null;
                          _keyPair.logicalKey = null;
                          _keyPair.androidAction = null;
                          _keyPair.androidIntentAction = null;
                          _keyPair.command = null;
                          _keyPair.screenshotPath = null;
                          _keyPair.inGameAction = action;
                          _keyPair.inGameActionValue = ingame;
                          widget.onUpdate();
                          setState(() {});
                        },
                      );
                    },
                  ).toList(),
                ),
              );
            } else {
              _keyPair.touchPosition = Offset.zero;
              _keyPair.physicalKey = null;
              _keyPair.logicalKey = null;
              _keyPair.androidAction = null;
              _keyPair.androidIntentAction = null;
              _keyPair.command = null;
              _keyPair.screenshotPath = null;
              _keyPair.inGameAction = action;
              _keyPair.inGameActionValue = null;
              widget.onUpdate();
              setState(() {});
            }
          },
        );
      },
    );
  }

  static const int _ergTargetMinW = 10;
  static const int _ergTargetDefaultW = 300;
  static const int _ergTargetMinPct = 10;
  static const int _ergTargetMaxPct = 300;
  static const int _ergTargetDefaultPct = 90;

  /// Whether a new preset starts in % FTP: a connected trainer is set to it.
  bool get _trainerErgInPercent => core.connection.proxyDevices.any(
    (d) => d.isConnected && d.activeShiftingConfig.ergUnit == ErgUnit.ftpPercent,
  );

  /// Asks for a "Set ERG target" preset, in watts or % FTP; null when
  /// cancelled.
  Future<({int value, bool percent})?> _promptErgTarget(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    const maxW = ErgPowerStepping.maxManualW;
    final saved = _keyPair.inGameAction;
    var percent = saved == InGameAction.ergSetTargetPct || (saved != InGameAction.ergSetTarget && _trainerErgInPercent);
    final current = (saved == InGameAction.ergSetTarget || saved == InGameAction.ergSetTargetPct)
        ? _keyPair.inGameActionValue
        : null;
    final controller = TextEditingController(
      text: '${current ?? (percent ? _ergTargetDefaultPct : _ergTargetDefaultW)}',
    );
    ({int value, bool percent})? parse(String text) {
      final value = int.tryParse(text.trim());
      if (value == null) return null;
      return (
        value: percent ? value.clamp(_ergTargetMinPct, _ergTargetMaxPct) : value.clamp(_ergTargetMinW, maxW),
        percent: percent,
      );
    }

    final result = await showDialog<({int value, bool percent})>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialogState) => BkInputDialog(
          title: Text(l10n.overlayFieldErgTarget),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Row(
                spacing: 8,
                children: [
                  for (final pct in [false, true])
                    Expanded(
                      child: (pct == percent ? Button.primary : Button.outline)(
                        key: ValueKey(pct ? 'erg-preset-unit-pct' : 'erg-preset-unit-w'),
                        onPressed: () => setDialogState(() {
                          if (percent == pct) return;
                          percent = pct;
                          controller.text = '${pct ? _ergTargetDefaultPct : _ergTargetDefaultW}';
                        }),
                        child: Text(pct ? l10n.zoneUnitFtpPercent : l10n.ergUnitWatts),
                      ),
                    ),
                ],
              ),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                features: [InputFeature.trailing(Text(percent ? '%' : 'W'))],
                onSubmitted: (value) => Navigator.of(c).pop(parse(value)),
              ),
              Text(
                percent
                    ? l10n.ergSetTargetDialogDescPercent(_ergTargetMinPct, _ergTargetMaxPct)
                    : l10n.ergSetTargetDialogDesc(maxW),
              ).small.muted,
            ],
          ),
          actions: [
            Button.outline(
              onPressed: () => Navigator.of(c).pop(null),
              child: Text(l10n.cancel),
            ),
            Button.primary(
              onPressed: () => Navigator.of(c).pop(parse(controller.text)),
              child: Text(l10n.save),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _showCommandDialog(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    if (Platform.isWindows || Platform.isLinux) {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Select command to run',
        type: FileType.any,
        allowMultiple: false,
      );
      if (result == null) {
        return;
      }
      final selectedPath = result.files.single.path?.trim();
      if (selectedPath == null || selectedPath.isEmpty) {
        buildToast(title: l10n.noExecutableSelected);
        return;
      }
      _setCommand(selectedPath);
      return;
    }

    final controller = TextEditingController(text: _keyPair.command ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => SafeArea(
        child: BkInputDialog(
          title: Text(context.i18n.launchShortcut),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              TextField(
                controller: controller,
                hintText: context.i18n.shortcutNameHint,
                autofocus: true,
                onTapOutside: (_) {
                  FocusScope.of(context).unfocus();
                },
              ),
              if (Platform.isMacOS)
                Text(context.i18n.launchShortcutDesc).small
              else
                Text(
                  'Note that Shortcuts on iOS are very limited: BikeControl needs to be in the foreground when you want to run the command, and your shortcut should have "Open BikeControl" as its first action so BikeControl can continue to trigger shortcuts.',
                ).xSmall,
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.i18n.cancel),
            ),
            if (_keyPair.command?.trim().isNotEmpty == true)
              TextButton(
                onPressed: () => Navigator.pop(context, ''),
                child: Text(AppLocalizations.of(context).clear),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(AppLocalizations.of(context).save),
            ),
          ],
        ),
      ),
    );

    if (result == null) {
      return;
    }

    final shortcutName = result.trim();
    _setCommand(shortcutName.isEmpty ? null : shortcutName);
  }

  void _setCommand(String? value) {
    _keyPair.command = value;

    if (_keyPair.command != null) {
      _keyPair.screenshotPath = null;
      _keyPair.physicalKey = null;
      _keyPair.logicalKey = null;
      _keyPair.modifiers = [];
      _keyPair.touchPosition = Offset.zero;
      _keyPair.inGameAction = null;
      _keyPair.inGameActionValue = null;
      _keyPair.androidAction = null;
      _keyPair.androidIntentAction = null;
    }

    widget.onUpdate();
    if (mounted) setState(() {});
  }

  Future<void> _showScreenshotDialog() async {
    final l10n = AppLocalizations.of(context);
    final path = await chooseScreenshotDirectory(
      current: _keyPair.screenshotPath,
      fallback: defaultScreenshotDirectory(
        environment: Platform.environment,
        isWindows: Platform.isWindows,
      ),
      dialogTitle: l10n.takeScreenshot,
      pick: ({String? initialDirectory, String? dialogTitle}) => FilePicker.platform.getDirectoryPath(
        initialDirectory: initialDirectory,
        dialogTitle: dialogTitle,
      ),
    );
    if (path == null) {
      return;
    }

    final hasWriteAccess = await _ensureScreenshotDirectoryWritable(path);
    if (!hasWriteAccess) {
      buildToast(title: l10n.cannotWriteFolder);
      return;
    }

    _setScreenshotPath(path);
  }

  Future<bool> _ensureScreenshotDirectoryWritable(String directoryPath) async {
    try {
      final directory = Directory(directoryPath);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }

      final testFile = File(
        '${directory.path}${Platform.pathSeparator}.bikecontrol-write-test-${DateTime.now().microsecondsSinceEpoch}',
      );
      await testFile.writeAsString('ok', flush: true);
      if (await testFile.exists()) {
        await testFile.delete();
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  void _setScreenshotPath(String? value) {
    _keyPair.screenshotPath = value;

    if (_keyPair.screenshotPath != null) {
      _keyPair.command = null;
      _keyPair.physicalKey = null;
      _keyPair.logicalKey = null;
      _keyPair.modifiers = [];
      _keyPair.touchPosition = Offset.zero;
      _keyPair.inGameAction = null;
      _keyPair.inGameActionValue = null;
      _keyPair.androidAction = null;
      _keyPair.androidIntentAction = null;
    }

    widget.onUpdate();
    if (mounted) setState(() {});
  }

  Future<void> _showCustomIntentDialog(BuildContext context) async {
    final controller = TextEditingController(text: _keyPair.androidIntentAction ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => SafeArea(
        child: BkInputDialog(
          title: Text(context.i18n.broadcastIntent),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: 8,
                children: [
                  Text(KeyPair.intentActionPrefix).muted,
                  Expanded(
                    child: TextField(
                      controller: controller,
                      hintText: context.i18n.intentSuffixHint,
                      autofocus: true,
                      onTapOutside: (_) {
                        FocusScope.of(context).unfocus();
                      },
                    ),
                  ),
                ],
              ),
              Text(
                context.i18n.broadcastIntentExplanation(KeyPair.intentActionPrefix),
              ).xSmall,
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.i18n.cancel),
            ),
            if (_keyPair.androidIntentAction?.trim().isNotEmpty == true)
              TextButton(
                onPressed: () => Navigator.pop(context, ''),
                child: Text(AppLocalizations.of(context).clear),
              ),
            TextButton(
              onPressed: () async {
                if (!await IAPManager.instance.ensureProForFeature(context)) {
                  return;
                }
                if (context.mounted) Navigator.pop(context, controller.text);
              },
              child: Text(AppLocalizations.of(context).save),
            ),
          ],
        ),
      ),
    );

    if (result == null) {
      return;
    }

    var action = result.trim();
    if (action.startsWith(KeyPair.intentActionPrefix)) {
      action = action.substring(KeyPair.intentActionPrefix.length);
    }
    _setAndroidIntentAction(action.isEmpty ? null : action);
  }

  void _setAndroidIntentAction(String? value) {
    _keyPair.androidIntentAction = value;

    if (_keyPair.androidIntentAction != null) {
      _keyPair.command = null;
      _keyPair.screenshotPath = null;
      _keyPair.physicalKey = null;
      _keyPair.logicalKey = null;
      _keyPair.modifiers = [];
      _keyPair.touchPosition = Offset.zero;
      _keyPair.inGameAction = null;
      _keyPair.inGameActionValue = null;
      _keyPair.androidAction = null;
    }

    widget.onUpdate();
    if (mounted) setState(() {});
  }

  Widget _buildProMenuItemLabel(String text, {bool isAllowedForOldPurchases = false}) {
    final isPro =
        IAPManager.instance.hasActiveSubscription ||
        (isAllowedForOldPurchases && IAPManager.instance.hasPurchasedBefore50RVC);
    if (isPro) {
      return Text(text);
    }

    return Row(
      children: [
        Expanded(child: Text(text)),
        const ProBadge(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        ),
      ],
    );
  }

  /// Asks the user whether to enable the Local connection method; on confirm,
  /// runs [enableLocalControl] and rebuilds so the local action cards reflect
  /// the new enabled state. Returns whether Local ended up enabled.
  Future<bool> _promptEnableLocal(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.i18n.enableLocalConnectionMethodTitle),
        content: Text(context.i18n.enableLocalConnectionMethodDescription),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.i18n.cancel),
          ),
          PrimaryButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.i18n.enable),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
    final enabled = await enableLocalControl(context);
    if (enabled && mounted) setState(() {});
    return enabled;
  }

  Future<void> _showModeDropdown(BuildContext context, SupportedMode supportedMode) async {
    final trainerApp = core.settings.getTrainerApp();

    final triggerForPredefined = widget.trigger == ButtonTrigger.doubleClick
        ? ButtonTrigger.singleClick
        : widget.trigger;
    final actionsWithInGameAction =
        [
          ...?trainerApp?.keymap.keyPairs
              .where((kp) => kp.trigger == triggerForPredefined)
              .distinctBy((kp) => kp.inGameAction),
          ...?trainerApp?.additionalKeyPairs,
        ].where(
          (kp) =>
              kp.inGameAction != null &&
              switch (supportedMode) {
                SupportedMode.keyboard => kp.physicalKey != null,
                SupportedMode.touch => kp.touchPosition != Offset.zero,
                SupportedMode.media => kp.isSpecialKey,
              },
        );

    final isEnabled =
        supportedMode == SupportedMode.keyboard &&
            (core.settings.getLocalEnabled() || core.settings.getRemoteKeyboardControlEnabled()) ||
        supportedMode == SupportedMode.touch &&
            (core.settings.getLocalEnabled() || core.settings.getRemoteControlEnabled()) ||
        supportedMode == SupportedMode.media && core.settings.getLocalEnabled();

    if (!isEnabled) {
      final enabled = await _promptEnableLocal(context);
      if (!enabled || !context.mounted) return;
    }
    if (actionsWithInGameAction.isNotEmpty) {
      showDropdown(
        context: context,
        builder: (c) => DropdownMenu(
          children: [
            MenuLabel(child: Text(context.i18n.predefinedAction(trainerApp?.name ?? 'App'))),
            ...actionsWithInGameAction.map((keyPairAction) {
              return MenuButton(
                leading: keyPairAction.inGameAction?.icon != null ? Icon(keyPairAction.inGameAction!.icon) : null,
                onPressed: (_) {
                  // Copy all properties from the selected predefined action
                  if (core.actionHandler.supportedModes.contains(SupportedMode.keyboard)) {
                    _keyPair.physicalKey = keyPairAction.physicalKey;
                    _keyPair.logicalKey = keyPairAction.logicalKey;
                    _keyPair.modifiers = List.of(keyPairAction.modifiers);
                  } else {
                    _keyPair.physicalKey = null;
                    _keyPair.logicalKey = null;
                    _keyPair.modifiers = [];
                  }
                  if (core.actionHandler.supportedModes.contains(SupportedMode.touch)) {
                    _keyPair.touchPosition = keyPairAction.touchPosition;
                  } else {
                    _keyPair.touchPosition = Offset.zero;
                  }
                  _keyPair.inGameAction = keyPairAction.inGameAction;
                  _keyPair.inGameActionValue = keyPairAction.inGameActionValue;
                  _keyPair.androidAction = null;
                  _keyPair.androidIntentAction = null;
                  _keyPair.command = keyPairAction.command;
                  _keyPair.screenshotPath = keyPairAction.screenshotPath;
                  setState(() {});
                  // Saves it: the picker beside the list (wide screens) has
                  // no close that would.
                  widget.onUpdate();
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      keyPairAction.inGameActionValue != null
                          ? keyPairAction.myWhooshEmote?.label ?? keyPairAction.buttons.first.displayName
                          : keyPairAction.inGameAction?.title ?? '',
                    ),
                    Text(switch (supportedMode) {
                      SupportedMode.keyboard => keyPairAction.logicalKey?.keyLabel ?? context.i18n.noActionAssigned,
                      SupportedMode.touch =>
                        'X:${keyPairAction.touchPosition.dx.toInt()}, Y:${keyPairAction.touchPosition.dy.toInt()}',
                      SupportedMode.media => throw UnimplementedError(),
                    }).muted.small,
                  ],
                ),
              );
            }),
            MenuDivider(),
            MenuLabel(child: Text(context.i18n.customModeAction(supportedMode.name.capitalize()))),
            MenuButton(
              leading: Icon(LucideIcons.pencil),
              onPressed: (_) {
                _editAction(supportedMode);
              },
              child: Text(context.i18n.customLabel),
            ),
          ],
        ),
      );
    } else {
      _editAction(supportedMode);
    }
  }

  /// The picker can be gone by the time the dialog or page closes (the
  /// embedded one is rebuilt when a press picks another button, the drawer
  /// can be closed): the edit is still applied and saved, only the rebuild
  /// is skipped.
  Future<void> _editAction(SupportedMode supportedMode) async {
    if (supportedMode == SupportedMode.keyboard) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false, // enable Escape key
        builder: (c) => HotKeyListenerDialog(
          customApp: core.actionHandler.supportedApp! as CustomApp,
          keyPair: _keyPair,
          trigger: widget.trigger,
        ),
      );
      _keyPair.androidAction = null;
      _keyPair.androidIntentAction = null;
      _keyPair.command = null;
      _keyPair.screenshotPath = null;
      if (mounted) setState(() {});
      widget.onUpdate();
    } else if (supportedMode == SupportedMode.touch) {
      if (_keyPair.touchPosition == Offset.zero) {
        _keyPair.touchPosition = Offset(50, 50);
      }
      _keyPair.physicalKey = null;
      _keyPair.logicalKey = null;
      _keyPair.androidAction = null;
      _keyPair.androidIntentAction = null;
      _keyPair.command = null;
      _keyPair.screenshotPath = null;
      await context.push(TouchAreaSetupPage(keyPair: _keyPair));
      if (mounted) setState(() {});
      widget.onUpdate();
    }
  }
}

/// The action picker laid out in place: each group's header in the grouped
/// style, its actions as tiles in a grid (three across when there is room,
/// two otherwise), anything else (notes, warnings, Unassign) full width.
/// Below this width the action picker opens as a bottom sheet, not a side
/// drawer: a phone has no room beside the page for a second column.
const double actionPickerSheetBreakpoint = 600;

bool useActionPickerSheet(BuildContext context) => MediaQuery.sizeOf(context).width < actionPickerSheetBreakpoint;

/// Opens [ButtonEditPage] (from [builder]) the way the screen suits: a bottom
/// sheet on phones, a drawer at the end on wider screens.
Future<void> openActionPicker({required BuildContext context, required WidgetBuilder builder}) {
  return openDrawer(
    context: context,
    builder: builder,
    position: useActionPickerSheet(context) ? OverlayPosition.bottom : OverlayPosition.end,
  );
}

/// A card too wide for half a row (it carries a trailing button or a long
/// subtitle): it and the other cards of its section take the full width.
class _WideTile extends StatelessWidget {
  const _WideTile({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _EmbeddedPicker extends StatelessWidget {
  const _EmbeddedPicker({required this.children});

  final List<Widget> children;

  static bool _isTile(Widget w) => w is SelectableCard || w is Builder || w is _WideTile;

  /// A destination with this many actions or fewer starts open.
  static const int _openUpTo = 3;

  /// Inside a destination panel: the panel's border and padding.
  static const double _panelInset = 2 * 12 + 2;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;

        // [items] laid out: cards in runs, heads between them. Outside a
        // panel the cards form a grid; inside one they are chips that size to
        // their names, so far more fit on a screen.
        List<Widget> layout(List<Widget> items, double width, {required bool chips}) {
          final columns = width >= 520 ? 3 : 2;
          final tileWidth = (width - gap * (columns - 1)) / columns;
          final out = <Widget>[];
          var run = <Widget>[];
          void flush() {
            if (run.isEmpty) return;
            // A section is either a grid or a list: when one of its cards
            // needs the full width, all of them get it, so none sits
            // half-width alone. Chips keep their own width beside a wide card.
            final asList = run.any((tile) => tile is _WideTile);
            out.add(
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final tile in run)
                    if (chips)
                      tile is _WideTile ? SizedBox(width: width, child: tile) : tile
                    else
                      SizedBox(width: asList ? width : tileWidth, child: tile),
                ],
              ),
            );
            run = [];
          }

          for (final child in items) {
            if (_isTile(child)) {
              run.add(child);
              continue;
            }
            flush();
            if (child is SizedBox && child.child == null) continue;
            out.add(
              switch (child) {
                // One head style for the whole picker: the intent groups'
                // icon, in a neutral hue for the sections that aren't a group.
                ColoredTitle(:final text, :final icon) => Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 2),
                  child: PickerSectionTitle(text: text, icon: icon ?? LucideIcons.layoutGrid),
                ),
                ActionGroupTitle() => Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 2),
                  child: child,
                ),
                DestructiveButton() => Align(alignment: AlignmentDirectional.centerStart, child: child),
                _ => child,
              },
            );
          }
          flush();
          return out;
        }

        // What a closed panel says about what's inside: its groups' names and
        // how many actions they hold.
        String summary(List<Widget> items) {
          final heads = [
            for (final item in items)
              if (item case ActionGroupTitle(:final group))
                ActionGroupTitle.nameOf(context, group)
              else if (item case ColoredTitle(:final text))
                text,
          ];
          final count = items.where(_isTile).length;
          return [...heads, context.i18n.actionDestinationActionCount(count)].join(' · ');
        }

        // The flat children, split at each destination's band; the list's
        // tail (the unassign button) belongs to none.
        final before = <Widget>[];
        final panels = <(ActionDestinationBand, List<Widget>)>[];
        final after = <Widget>[];
        for (final child in children) {
          if (child is ActionDestinationBand) {
            panels.add((child, []));
          } else if (child is DestructiveButton || after.isNotEmpty) {
            after.add(child);
          } else if (panels.isEmpty) {
            before.add(child);
          } else {
            panels.last.$2.add(child);
          }
        }
        // The trainer app and this device always open, as does the destination holding the
        // current action and one so small (three actions or fewer) that a
        // summary would hide no more than it says; with nothing assigned yet,
        // so does the first one.
        final anyHolds = panels.any((p) => p.$1.holdsCurrentAction);

        return SelectableCardMinLines(
          lines: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              ...layout(before, constraints.maxWidth, chips: false),
              for (final (i, (band, items)) in panels.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 8 : 4),
                  child: ActionDestinationPanel(
                    key: ValueKey(band.destination),
                    band: band,
                    summary: summary(items),
                    initiallyExpanded:
                        band.holdsCurrentAction ||
                        band.destination == ActionDestination.trainerApp ||
                        band.destination == ActionDestination.thisDevice ||
                        items.where(_isTile).length <= _openUpTo ||
                        (!anyHolds && i == 0),
                    child: PickerChips(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: layout(items, constraints.maxWidth - _panelInset, chips: true),
                      ),
                    ),
                  ),
                ),
              if (after.isNotEmpty) const SizedBox(height: 8),
              ...layout(after, constraints.maxWidth, chips: false),
            ],
          ),
        );
      },
    );
  }
}

/// Cards below are chips: as wide as their name, one icon, no tile.
class PickerChips extends InheritedWidget {
  const PickerChips({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PickerChips>() != null;

  @override
  bool updateShouldNotify(PickerChips oldWidget) => false;
}

/// Makes every [SelectableCard] below at least [lines] lines of title tall.
class SelectableCardMinLines extends InheritedWidget {
  const SelectableCardMinLines({super.key, required this.lines, required super.child});

  final int lines;

  static int? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SelectableCardMinLines>()?.lines;

  @override
  bool updateShouldNotify(SelectableCardMinLines oldWidget) => oldWidget.lines != lines;
}

class SelectableCard extends StatelessWidget {
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final IconData? icon;
  final bool isActive;
  final String? value;
  final VoidCallback? onPressed;
  final bool isProOnly;
  final AlignmentGeometry alignment;

  /// Square at the bottom left when something hangs under the card as part
  /// of it (a shift's gears per press).
  final bool attachedBelow;

  /// The icon tile's edge on a card in the action picker.
  static const double pickerIconTileSize = 28;

  const SelectableCard({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.trailing,
    required this.isActive,
    this.value,
    required this.onPressed,
    this.isProOnly = false,
    this.alignment = Alignment.topLeft,
    this.attachedBelow = false,
  });

  /// In the action picker ([SelectableCardMinLines]) a card without a
  /// subtitle is as tall as that many lines of its title, so a grid row of
  /// one- and two-line names lines up. An invisible blank text of that many
  /// lines, in the title's own style, sets the height.
  static Widget _withMinLines(BuildContext context, Widget title, {required bool hasSubtitle}) {
    final lines = SelectableCardMinLines.of(context);
    if (lines == null || lines < 2 || hasSubtitle) return title;
    return Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        ExcludeSemantics(child: Opacity(opacity: 0, child: Text('\n' * (lines - 1)))),
        title,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPro = IAPManager.instance.hasActiveSubscription;

    // Button keeps a static neutral border at all times; the colored "active"
    // ring is drawn as an overlay so AnimatedOpacity can cross-fade it in/out
    // without shadcn's internal style swap snapping between two border colors.
    //
    // The Stack keeps its default loose fit: passing constraints through
    // handed the card an unbounded height inside scrolling drawers (the
    // subscription sheet), which crashed layout. The onboarding app grid
    // that once needed passthrough has its own tile widget now.
    final cs = Theme.of(context).colorScheme;
    final radius = attachedBelow
        ? const BorderRadius.only(
            topLeft: Radius.circular(12),
            topRight: Radius.circular(12),
            bottomRight: Radius.circular(12),
          )
        : const BorderRadius.all(Radius.circular(12));
    // In the action picker the cards are dense: many of them, scanned fast.
    final inPicker = SelectableCardMinLines.of(context) != null;
    // Inside a destination panel: a chip, as wide as its name.
    final chip = PickerChips.of(context);
    final iconWidget = icon == null
        ? null
        : icon == LucideIcons.trash2
        ? Padding(
            padding: const EdgeInsets.only(top: 3.0),
            child: Icon(icon, color: cs.destructive),
          )
        : chip
        ? Icon(icon, size: 16, color: bkAccentText(context))
        // In the picker's grid the icon sits on the brand's icon tile, as in
        // the grouped rows elsewhere, large enough to scan by.
        : inPicker
        ? BkIconTile(icon: icon, size: pickerIconTileSize)
        : Padding(padding: const EdgeInsets.only(top: 3.0), child: Icon(icon));
    // The dense picker card leaves no room above its name: keep the name
    // clear of the PRO badge in the corner.
    final titleWidget = Padding(
      padding: EdgeInsetsDirectional.only(end: inPicker && isProOnly && !isPro ? 36 : 0),
      child: chip
          ? title.small.medium
          : _withMinLines(context, title, hasSubtitle: (value != null && isActive) || subtitle != null),
    );
    return Stack(
      children: [
        Button.outline(
          style:
              ButtonStyle(
                    variance: ButtonVariance.outline,
                    density: inPicker ? ButtonDensity.dense : ButtonDensity.normal,
                  )
                  .withBorder(
                    // A tile, not an outlined box: the fill separates it; the
                    // hairline only shows on hover/focus.
                    border: Border.all(color: const Color(0x00000000), width: 2),
                    hoverBorder: Border.all(color: cs.border, width: 2),
                    focusBorder: Border.all(color: cs.ring, width: 2),
                  )
                  .withBorderRadius(borderRadius: radius, hoverBorderRadius: radius, focusBorderRadius: radius)
                  .withBackgroundColor(
                    color: isActive ? Color.alphaBlend(cs.primary.withValues(alpha: 0.14), cs.muted) : cs.muted,
                    hoverColor: Color.alphaBlend(cs.foreground.withValues(alpha: 0.05), cs.muted),
                  ),
          onPressed: () async {
            if (isProOnly && !isPro) {
              await showGoProDialog(context);
            } else {
              onPressed?.call();
            }
          },
          alignment: alignment,
          child: Container(
            width: chip ? null : double.infinity,
            padding: EdgeInsets.symmetric(vertical: inPicker && !chip ? 0 : 2.0, horizontal: inPicker ? 4 : 0),
            child: Basic(
              // Half a row in the picker's grid: a tighter icon gap leaves the
              // name room for its longest word.
              contentSpacing: chip ? 8 : (inPicker ? 10 : null),
              leadingAlignment: Alignment.centerLeft,
              leading: iconWidget,
              title: titleWidget,
              subtitle: value != null && isActive ? Text(value!) : subtitle,
              trailing: trailing,
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              opacity: isActive ? 1.0 : 0.0,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: cs.primary, width: 2),
                ),
              ),
            ),
          ),
        ),
        if (isProOnly && !isPro)
          Positioned(
            top: 0,
            right: 0,
            child: const ProBadge(
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(8),
                topRight: Radius.circular(12),
              ),
            ),
          ),
      ],
    );
  }
}
