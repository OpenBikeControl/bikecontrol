import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart' show recordError, shownKeymapName;
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/reduced_motion.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/utils/trainer_setup.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_3d_viewport.dart';
import 'package:bike_control/widgets/keymap/button_detail.dart';
import 'package:bike_control/widgets/keymap/mapping.dart';
import 'package:bike_control/widgets/keymap_explanation.dart' show pressSelection, KeymapExplanation;
import 'package:bike_control/widgets/status_icon.dart';
import 'package:bike_control/widgets/ui/beta_pill.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/openbikecontrol_logo.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

enum _ButtonFilter { all, left, right, unassigned }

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
  var _cameraRequest = (id: 0, mode: Controller3DViewMode.overview);
  final _viewKey = GlobalKey();
  Controller3DModel? _model;
  bool _failed = false;
  _ButtonFilter _filter = _ButtonFilter.all;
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
        _revealButton(picked.button, keymap);
      }
    });
  }

  void _includeButton(ControllerButton button, Keymap keymap) {
    if (_filter == _ButtonFilter.unassigned) {
      if (keymap.hasAnyMappedAction(button)) _filter = _ButtonFilter.all;
    } else if (_filter != _ButtonFilter.all) {
      _filter = _sideOf(button) == 'right' ? _ButtonFilter.right : _ButtonFilter.left;
    }
  }

  void _selectFilter(_ButtonFilter filter) {
    final mode = switch (filter) {
      _ButtonFilter.left => Controller3DViewMode.leftHood,
      _ButtonFilter.right => Controller3DViewMode.rightHood,
      _ButtonFilter.all || _ButtonFilter.unassigned => Controller3DViewMode.overview,
    };
    setState(() {
      _filter = filter;
      _cameraRequest = (id: _cameraRequest.id + 1, mode: mode);
    });
  }

  void _revealButton(ControllerButton button, Keymap keymap, {bool scroll = true}) {
    setState(() {
      _cameraRequest = (id: _cameraRequest.id + 1, mode: Controller3DViewMode.focusedButton);
      _includeButton(button, keymap);
    });
    if (!scroll) return;
    final view = _viewKey.currentContext;
    if (view != null) {
      Scrollable.ensureVisible(
        view,
        duration: prefersReducedMotion(context) ? Duration.zero : const Duration(milliseconds: 220),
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
    final l = context.i18n;
    final left = side == 'left';
    return switch (name) {
      'keypad' || 'onelap' => l.guideButtons,
      'zwift_click_v2' => left ? l.guideLeftPuck : l.guideRightPuck,
      'zwift_play' => left ? l.guideLeftPod : l.guideRightPod,
      'shifters' || 'di2' || 'sram_axs' => left ? l.shimanoShifterLeft : l.shimanoShifterRight,
      _ => left ? l.guideLeftHood : l.guideRightHood,
    };
  }

  String _sideOf(ControllerButton button) {
    final anchor = _model?.buttonsById[button.name];
    if (anchor != null) return anchor.side;
    final lower = button.name.toLowerCase();
    if (lower.contains('right') || const {'a', 'b', 'y', 'z'}.contains(lower)) return 'right';
    return 'left';
  }

  Future<void> _openTriggerEditor(ControllerButton button, ButtonTrigger trigger) async {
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
                            BetaPill(text: context.i18n.customLabel.toUpperCase())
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
                if (a is CustomApp) BetaPill(text: context.i18n.customLabel.toUpperCase()),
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
                followRightSideOnly();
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

  Widget _buildFilterPills(BuildContext context, int leftCount, int rightCount, int unassignedCount) {
    final cs = Theme.of(context).colorScheme;
    Widget pill(_ButtonFilter f, String label) {
      final active = _filter == f;
      return BkTappable(
        onPressed: () => _selectFilter(f),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: active ? cs.primary : cs.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? cs.primary : cs.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (f == _ButtonFilter.unassigned) const UnassignedBadge(size: 16),
              Flexible(
                child: Text(
                  label,
                  style: context.typography.xSmall.copyWith(
                    fontWeight: FontWeight.w600,
                    color: active ? cs.primaryForeground : cs.mutedForeground,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        pill(_ButtonFilter.all, '${context.i18n.guideAll} (${leftCount + rightCount})'),
        if (leftCount > 0 && rightCount > 0) ...[
          pill(_ButtonFilter.left, '${_title('left')} ($leftCount)'),
          pill(_ButtonFilter.right, '${_title('right')} ($rightCount)'),
        ],
        pill(_ButtonFilter.unassigned, '${context.i18n.guideUnassigned} ($unassignedCount)'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = core.actionHandler.supportedApp;
    if (app == null) return const SizedBox.shrink();
    final keymap = app.keymap;
    _listenKeymap(keymap);

    final buttons = mappingButtonsOf(widget.device);
    final leftCount = buttons.where((b) => _sideOf(b) == 'left').length;
    final rightCount = buttons.length - leftCount;
    final unassigned = buttons.where((b) => !keymap.hasAnyMappedAction(b)).toList();
    final filters = _buildFilterPills(context, leftCount, rightCount, unassigned.length);
    final visibleButtons = switch (_filter) {
      _ButtonFilter.all => buttons,
      _ButtonFilter.unassigned => unassigned,
      _ButtonFilter.left || _ButtonFilter.right => buttons.where((b) => _sideOf(b) == _filter.name).toList(),
    };
    final model = _model;
    final height = widget.wide
        ? (MediaQuery.sizeOf(context).height * .55).clamp(420.0, 640.0)
        : (MediaQuery.sizeOf(context).height * .64).clamp(480.0, 620.0);
    final list = visibleButtons.isEmpty
        ? Text(context.i18n.guideAllAssigned, style: context.typography.small)
        : KeymapExplanation(
            keymap: keymap,
            filterDevice: widget.device,
            selection: widget.selection,
            onUpdate: widget.onChanged,
            master: widget.wide,
            modelButtons: visibleButtons,
            onModelPick: (button) {
              // Phone rows expand in place. Keep their triggers in view.
              _revealButton(button, keymap, scroll: widget.wide);
            },
          );
    final modelView = model == null
        ? SizedBox(
            height: height,
            child: Center(
              child: _failed ? Text(context.i18n.guideUnavailable) : const Icon(LucideIcons.box, size: 32),
            ),
          )
        : Controller3DViewport(
            model: model,
            availableButtons: widget.device.availableButtons,
            keymap: keymap,
            selectedButton: visibleButtons.contains(widget.selection.button) ? widget.selection.button : null,
            unassignedIds: _filter == _ButtonFilter.unassigned ? {for (final b in unassigned) b.name} : null,
            height: height,
            cameraRequest: _cameraRequest,
            onEditTrigger: _openTriggerEditor,
            onButtonSelected: (_, button) {
              final active = mappingActiveTriggers(keymap, button);
              final trig = active.isNotEmpty ? active.first : ButtonTrigger.singleClick;
              widget.selection.select(widget.device, button, trigger: trig);
              setState(() => _includeButton(button, keymap));
            },
          );

    final brand = switch (model?.modelName) {
      'onelap' => 'Magene',
      'thinkrider_vs200' => 'ThinkRider',
      'cycplus_bc2' => 'CYCPLUS',
      _ => 'Zwift',
    };
    final viewport = Column(
      key: _viewKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        modelView,
        if (model != null)
          Text(
            switch (model.modelName) {
              'keypad' => context.i18n.guideKeypad,
              'zwift_ride' when widget.device.runtimeType != ZwiftRide => context.i18n.guideBars,
              'shifters' || 'di2' || 'sram_axs' => context.i18n.guideShifters,
              _ => context.i18n.guideIndependent(brand),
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
          viewport,
          _buildProfileBar(context),
          filters,
          list,
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        viewport,
        _buildProfileBar(context),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 350,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  filters,
                  list,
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
