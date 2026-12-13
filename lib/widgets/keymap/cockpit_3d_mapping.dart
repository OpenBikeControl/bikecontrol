import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart' show recordError, shownKeymapName;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_3d_viewport.dart';
import 'package:bike_control/widgets/keymap/button_detail.dart';
import 'package:bike_control/widgets/keymap/hold_action_warning.dart';
import 'package:bike_control/widgets/keymap/mapping.dart';
import 'package:bike_control/widgets/keymap_explanation.dart' show pressSelection;
import 'package:bike_control/widgets/status_icon.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/beta_pill.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/button_widget.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/openbikecontrol_logo.dart';
import 'package:bike_control/widgets/ui/pro_badge.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

enum _HoodFilter { all, left, right }

/// Option D experimental button-mapping experience for controllers with a
/// supported 3D model.
///
/// Places an interactive, animated 3D cockpit viewport at the top that orbits
/// and zooms straight onto whichever button is selected (even side shift
/// rockers, rear steering paddles, or lower drop buttons), paired with a
/// Left/Right grouped button list and the detail inspector.
class Cockpit3DMappingView extends StatefulWidget {
  final BaseDevice device;
  final MappingSelection selection;
  final bool wide;
  final VoidCallback onChanged;

  const Cockpit3DMappingView({
    super.key,
    required this.device,
    required this.selection,
    required this.wide,
    required this.onChanged,
  });

  @override
  State<Cockpit3DMappingView> createState() => _Cockpit3DMappingViewState();
}

class _Cockpit3DMappingViewState extends State<Cockpit3DMappingView> {
  final _viewKey = GlobalKey();
  Controller3DModel? _model;
  bool _failed = false;
  _HoodFilter _filter = _HoodFilter.all;
  StreamSubscription<BaseNotification>? _actionSub;
  StreamSubscription<void>? _keymapSub;
  Keymap? _listenedKeymap;

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_onStateChanged);
    _loadModel();
    _actionSub = core.connection.actionStream.listen((data) {
      if (!mounted) return;
      final keymap = core.actionHandler.supportedApp?.keymap;
      if (keymap == null) return;
      final picked = pressSelection(data, keymap);
      if (picked != null && data is GestureNotification && data.device.uniqueId == widget.device.uniqueId) {
        widget.selection.select(data.device, picked.button, trigger: picked.trigger);
        _revealButton(picked.button);
      }
    });
  }

  void _revealButton(ControllerButton button) {
    if (!widget.wide) {
      setState(() => _filter = _sideOf(button) == 'right' ? _HoodFilter.right : _HoodFilter.left);
    }
    final view = _viewKey.currentContext;
    if (view != null) {
      Scrollable.ensureVisible(
        view,
        duration: const Duration(milliseconds: 220),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    }
  }

  Future<void> _loadModel() async {
    try {
      final model = await Controller3DRegistry.loadFor(widget.device);
      if (mounted) setState(() => _model = model);
    } catch (error, stack) {
      debugPrint("3D model load failed $error $stack");
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onStateChanged);
    _actionSub?.cancel();
    _keymapSub?.cancel();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _listenKeymap(Keymap keymap) {
    if (identical(keymap, _listenedKeymap)) return;
    _keymapSub?.cancel();
    _listenedKeymap = keymap;
    _keymapSub = keymap.updateStream.listen((_) => _onStateChanged());
  }

  String _title(String side) {
    final name = _model?.modelName;
    if (name == 'keypad' || name == 'onelap') return 'Buttons';
    final prefix = side == 'left' ? 'Left' : 'Right';
    return switch (name) {
      'zwift_click_v2' => '$prefix puck',
      'zwift_play' => '$prefix pod',
      'shifters' => '$prefix shifter',
      _ => '$prefix hood',
    };
  }

  String _sideOf(ControllerButton button) {
    final anchor = _model?.buttonsById[button.name];
    if (anchor != null) return anchor.side;
    final lower = button.name.toLowerCase();
    if (lower.contains('right') || const {'a', 'b', 'y', 'z'}.contains(lower)) return 'right';
    return 'left';
  }

  String _zoneLabelOf(ControllerButton button) {
    final group = _model?.buttonsById[button.name]?.group;
    return switch (group) {
      'key' => '#${_model!.buttonsById[button.name]!.short}',
      'shift' => 'Shift',
      'side' => 'Side',
      'paddle' => 'Paddle',
      'drop' => 'Drop',
      _ => 'Face',
    };
  }

  List<ControllerButton> _orderedSideButtons(String side) {
    final buttons = widget.device.availableButtons.toSet().where((b) => _sideOf(b) == side).toList();
    if (_model?.modelName == 'keypad') return buttons;
    // Order cleanly: Face -> Side shifters -> Paddles -> Drop buttons
    const order = {'face': 0, 'side': 1, 'paddle': 2, 'drop': 3};
    buttons.sort((a, b) {
      final ga = order[_model?.buttonsById[a.name]?.group ?? 'face'] ?? 0;
      final gb = order[_model?.buttonsById[b.name]?.group ?? 'face'] ?? 0;
      if (ga != gb) return ga.compareTo(gb);
      return a.displayName.compareTo(b.displayName);
    });
    return buttons;
  }

  Future<void> _openMobileTriggerEditor(ControllerButton button, ButtonTrigger trigger) async {
    final app = core.actionHandler.supportedApp;
    if (app == null) return;
    final edited = await resolveTriggerEdit(
      context,
      keymap: app.keymap,
      device: widget.device,
      button: button,
      trigger: trigger,
    );
    if (!mounted || edited == null) return;
    widget.selection.select(widget.device, button, trigger: trigger);
    final keyPair = edited.getOrCreateKeyPair(button, trigger: trigger);
    await openActionPicker(
      context: context,
      builder: (_) => ButtonEditPage(
        device: widget.device,
        keyPair: keyPair,
        keymap: edited,
        trigger: trigger,
        onUpdate: () {
          edited.signalUpdate();
          persistMappingEdit();
          widget.onChanged();
          if (mounted) setState(() {});
        },
      ),
    );
    persistMappingEdit();
    widget.onChanged();
    if (mounted) setState(() {});
  }

  List<SupportedApp> _getAllApps() {
    final baseApp = core.settings.getTrainerApp();
    final customProfiles = core.settings.getCustomAppProfiles();
    final customApps = customProfiles.map((profile) {
      final customApp = CustomApp(profileName: profile);
      final savedKeymap = core.settings.getCustomAppKeymap(profile);
      if (savedKeymap != null) {
        try {
          customApp.decodeKeymap(savedKeymap);
        } catch (e, s) {
          recordError(e, s, context: 'Cockpit3DMappingView.getAllApps');
        }
      }
      return customApp;
    }).toList();
    if (customApps.isEmpty) customApps.add(CustomApp());
    return [if (baseApp != null) baseApp, ...customApps];
  }

  Widget _buildProfileBar(BuildContext context) {
    final app = core.actionHandler.supportedApp;
    if (app == null) return const SizedBox.shrink();
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: Select<SupportedApp?>(
            value: app,
            popup: SelectPopup(
              items: SelectItemList(
                children: [
                  ..._getAllApps().map(
                    (a) => SelectItemButton(
                      value: a,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(child: Text(a.name)),
                          if (a is CustomApp)
                            BetaPill(text: 'CUSTOM')
                          else if (a.supports(AppConnectionMethod.obpBle) ||
                              a.supports(AppConnectionMethod.obpMdns) ||
                              a.supports(AppConnectionMethod.obpDirCon))
                            OpenBikeControlLogo(),
                        ],
                      ),
                    ),
                  ),
                  SelectItemButton(
                    value: CustomApp(profileName: 'New'),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(LucideIcons.plus, color: Theme.of(context).colorScheme.mutedForeground),
                        Expanded(child: Text(context.i18n.createNewKeymap).normal.muted),
                      ],
                    ),
                  ),
                ],
              ),
            ).call,
            itemBuilder: (c, a) => Row(
              spacing: 8,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(shownKeymapName(a!.name))),
                if (a is CustomApp) BetaPill(text: 'CUSTOM'),
              ],
            ),
            placeholder: Text(context.i18n.selectKeymap),
            onChanged: (picked) async {
              if (picked == null) return;
              if (picked.name == 'New') {
                final name = await KeymapManager().showNewProfileDialog(context);
                if (name != null && name.isNotEmpty) {
                  final customApp = CustomApp(profileName: name);
                  core.actionHandler.init(customApp);
                  await core.settings.setKeyMap(customApp);
                  if (mounted) setState(() {});
                  widget.onChanged();
                }
              } else {
                core.actionHandler.init(picked);
                await core.settings.setKeyMap(picked);
                if (mounted) setState(() {});
                widget.onChanged();
              }
            },
          ),
        ),
        Tooltip(
          tooltip: (c) => TooltipContainer(child: Text(context.i18n.keymapSyncLabel)),
          child: Semantics(
            label: context.i18n.keymapSyncLabel,
            child: StatusIcon(
              status: IAPManager.instance.isProEnabled,
              icon: LucideIcons.cloudUpload,
              started: IAPManager.instance.isProEnabled,
              onPressed: IAPManager.instance.isProEnabled
                  ? null
                  : () => IAPManager.instance.ensureProForFeature(
                      context,
                      featureName: context.i18n.synchronizeAcrossDevices,
                    ),
            ),
          ),
        ),
        KeymapManager().getManageProfileDialog(
          context,
          app is CustomApp ? app.name : null,
          onDone: () {
            if (mounted) setState(() {});
            widget.onChanged();
          },
        ),
      ],
    );
  }

  Widget _buildButtonRow(BuildContext context, ControllerButton button, Keymap keymap) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selection.isSelected(widget.device, button);
    final active = mappingActiveTriggers(keymap, button);
    final firstAction = active.isEmpty ? null : keymap.getKeyPair(button, trigger: active.first)?.toString();
    final extra = active.length > 1 ? ' +${active.length - 1}' : '';
    final holdWarning = mappingHasHoldActionOnClick(keymap, button);
    final zone = _zoneLabelOf(button);

    return BkTappable(
      key: ValueKey('mapping-row-${button.name}'),
      wash: true,
      selected: selected,
      onPressed: () {
        final trig = active.isNotEmpty ? active.first : ButtonTrigger.singleClick;
        widget.selection.select(widget.device, button, trigger: trig);
        _revealButton(button);
      },
      child: ColoredBox(
        color: selected ? cs.primary.withValues(alpha: 0.14) : const Color(0x00000000),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            spacing: 10,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: selected ? cs.primary : const Color(0x00000000), width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: ButtonWidget(button: button, size: 26),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Flexible(
                          child: Text(
                            button.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (zone != 'Face')
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: cs.muted,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              zone,
                              style: context.typography.xSmall.copyWith(
                                fontSize: 9.5,
                                color: cs.mutedForeground,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (firstAction != null)
                      Row(
                        spacing: 4,
                        children: [
                          if (holdWarning) const HoldActionMarker(),
                          Flexible(
                            child: Text(
                              '$firstAction$extra',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        context.i18n.noActionAssignedShort,
                        style: context.typography.xSmall.copyWith(color: cs.mutedForeground.withValues(alpha: 0.65)),
                      ),
                  ],
                ),
              ),
              Icon(
                LucideIcons.chevronRight,
                size: 14,
                color: selected ? bkAccentText(context) : cs.mutedForeground,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroupedList(
    BuildContext context,
    Keymap keymap,
    List<ControllerButton> left,
    List<ControllerButton> right,
  ) {
    final cs = Theme.of(context).colorScheme;
    Widget groupCard(String title, List<ControllerButton> items) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title.toUpperCase(),
                  style: context.typography.xSmall.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: cs.mutedForeground,
                  ),
                ),
                Text(
                  '${items.length}',
                  style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: cs.card,
              borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
              boxShadow: bkCardShadow(context),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, btn) in items.indexed) ...[
                    if (i > 0) const BkGroupedDivider(indent: 50),
                    _buildButtonRow(context, btn, keymap),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      key: const ValueKey('mapping-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (_filter == _HoodFilter.all || _filter == _HoodFilter.left) groupCard(_title('left'), left),
        if (_filter == _HoodFilter.all || _filter == _HoodFilter.right) groupCard(_title('right'), right),
      ],
    );
  }

  Widget _buildFilterPills(BuildContext context, int leftCount, int rightCount) {
    final cs = Theme.of(context).colorScheme;
    Widget pill(_HoodFilter f, String label) {
      final active = _filter == f;
      return BkTappable(
        onPressed: () => setState(() => _filter = f),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: active ? cs.primary : cs.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? cs.primary : cs.border),
          ),
          child: Text(
            label,
            style: context.typography.xSmall.copyWith(
              fontWeight: FontWeight.w600,
              color: active ? cs.primaryForeground : cs.mutedForeground,
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (widget.wide) pill(_HoodFilter.all, 'All (${leftCount + rightCount})'),
        pill(_HoodFilter.left, '${_title('left')} ($leftCount)'),
        pill(_HoodFilter.right, '${_title('right')} ($rightCount)'),
      ],
    );
  }

  Widget _buildMobilePinnedSelection(BuildContext context, Keymap keymap) {
    final cs = Theme.of(context).colorScheme;
    final button = widget.selection.button;
    if (button == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(cs.primary.withValues(alpha: 0.07), cs.card),
        borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
        border: Border.all(color: cs.primary, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 10,
            children: [
              ButtonWidget(button: button, size: 36),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(button.displayName, style: context.typography.base.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      '${_title(_sideOf(button))} · ${_zoneLabelOf(button)}',
                      style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            spacing: 6,
            children: [
              for (final trigger in ButtonTrigger.values)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final kp = keymap.getKeyPair(button, trigger: trigger);
                      final hasAction = kp != null && !kp.hasNoAction;
                      final pro = mappingTriggerIsPro(keymap, button, trigger);
                      return BkTappable(
                        key: ValueKey('mapping-trigger-${button.name}-${trigger.name}'),
                        onPressed: () => _openMobileTriggerEditor(button, trigger),
                        borderRadius: BorderRadius.circular(10),
                        color: cs.card,
                        wash: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: cs.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Wrap(
                                spacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    trigger.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                                  ),
                                  if (pro) const ProBadge(padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1)),
                                ],
                              ),
                              Text(
                                hasAction ? kp.toString() : context.i18n.noActionAssignedShort,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.typography.xSmall.copyWith(
                                  fontWeight: hasAction ? FontWeight.w600 : FontWeight.w400,
                                  color: hasAction ? cs.foreground : cs.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = core.actionHandler.supportedApp;
    if (app == null) return const SizedBox.shrink();
    final keymap = app.keymap;
    _listenKeymap(keymap);
    widget.selection.ensureFor(widget.device);

    final left = _orderedSideButtons('left');
    final right = _orderedSideButtons('right');

    final paired = left.isNotEmpty && right.isNotEmpty;
    final model = _model;
    if (!paired) {
      _filter = _HoodFilter.all;
    } else if (model != null && !widget.wide && _filter == _HoodFilter.all) {
      _filter = _sideOf(widget.selection.button!) == 'right' ? _HoodFilter.right : _HoodFilter.left;
    }

    final modelView = model == null
        ? SizedBox(
            height: widget.wide ? 310 : 250,
            child: Center(child: _failed ? const Text('3D preview unavailable') : const CircularProgressIndicator()),
          )
        : Controller3DViewport(
            model: model,
            availableButtons: widget.device.availableButtons,
            keymap: keymap,
            selectedButton: widget.selection.button,
            height: widget.wide ? 310 : 250,
            onButtonSelected: (button) {
              final active = mappingActiveTriggers(keymap, button);
              final trig = active.isNotEmpty ? active.first : ButtonTrigger.singleClick;
              widget.selection.select(widget.device, button, trigger: trig);
              if (!widget.wide) {
                setState(() => _filter = _sideOf(button) == 'right' ? _HoodFilter.right : _HoodFilter.left);
              }
            },
          );

    final viewport = Column(
      key: _viewKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        modelView,
        if (model != null)
          Text(
            switch (model.modelName) {
              'keypad' => 'Numbered by input order. Physical positions are unknown.',
              'zwift_ride' when widget.device.runtimeType != ZwiftRide =>
                'Schematic handlebars. Button positions may vary.',
              'shifters' => 'Schematic shifters. Button positions may vary.',
              _ =>
                'Independent button guide. BikeControl is not affiliated with or endorsed by ${model.modelName == 'onelap' ? 'Magene' : 'Zwift'}.',
            },
            textAlign: TextAlign.center,
            style: context.typography.xSmall.copyWith(color: Theme.of(context).colorScheme.mutedForeground),
          ),
      ],
    );

    if (!widget.wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _buildProfileBar(context),
          viewport,
          _buildMobilePinnedSelection(context, keymap),
          if (paired) _buildFilterPills(context, left.length, right.length),
          _buildGroupedList(context, keymap, left, right),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _buildProfileBar(context),
        viewport,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 310,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  if (paired) _buildFilterPills(context, left.length, right.length),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 540),
                    child: SingleChildScrollView(
                      child: _buildGroupedList(context, keymap, left, right),
                    ),
                  ),
                ],
              ),
            ),
            const Gap(24),
            Expanded(
              child: KeymapButtonDetail(
                selection: widget.selection,
                onUpdate: () {
                  if (mounted) setState(() {});
                  widget.onChanged();
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}
