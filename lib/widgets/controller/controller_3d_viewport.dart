import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/reduced_motion.dart';
import 'package:bike_control/widgets/controller/controller_3d_ink.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_assignment_card.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Camera framing mode for [Controller3DViewport].
enum Controller3DViewMode {
  overview,
  leftHood,
  rightHood,
  focusedButton,
}

/// Interactive 3D controller viewport, drawn as a clean contour illustration.
///
/// Renders a [Controller3DModel] as ink on flat paper (white
/// in light theme, near-black in dark), with hidden lines removed and the
/// hardware colors of the buttons kept. Supports drag-to-orbit inspection and
/// smooth animated camera flights that swing around and zoom directly onto
/// any selected button — including side shift rockers, rear steering paddles,
/// and drop buttons.
class Controller3DViewport extends StatefulWidget {
  final Controller3DModel model;
  final List<ControllerButton> availableButtons;
  final Keymap? keymap;

  /// Ride cards use an unframed overview with a short hover caption.
  final String Function(ControllerButton)? previewLabel;

  /// Temporary focus from the adjacent assignment list, independent of presses.
  final ControllerButton? listPreview;
  final int pressGeneration;
  bool get compact => previewLabel != null;
  final ControllerButton? selectedButton;

  /// In a compact view the anchor is the projected button's hit area.
  final void Function(BuildContext anchor, ControllerButton button) onButtonSelected;
  final double height;
  // The sequence distinguishes repeated taps on the same filter after orbiting.
  final ({int id, Controller3DViewMode mode}) cameraRequest;
  final Set<String>? unassignedIds;
  final void Function(ControllerButton, ButtonTrigger)? onEditTrigger;

  const Controller3DViewport({
    super.key,
    required this.model,
    required this.availableButtons,
    required this.keymap,
    required this.selectedButton,
    required this.onButtonSelected,
    this.height = 290,
    this.previewLabel,
    this.listPreview,
    this.pressGeneration = 0,
    this.cameraRequest = const (id: 0, mode: Controller3DViewMode.overview),
    this.unassignedIds,
    this.onEditTrigger,
  }) : assert(onEditTrigger == null || keymap != null);

  @override
  State<Controller3DViewport> createState() => _Controller3DViewportState();
}

class _Controller3DViewportState extends State<Controller3DViewport> with TickerProviderStateMixin {
  late final AnimationController _cameraAnim;
  late final AnimationController _pulseAnim;

  CameraPose? _fromPose;
  CameraPose? _toPose;
  CameraPose? _currentPose;
  CameraPose? _beforePreview;
  Map<String, Offset> _visibleBeforePreview = const {};
  static const _fullView = Rect.fromLTWH(0, 0, 1, 1);
  Rect _view = _fullView, _fromView = _fullView, _toView = _fullView;
  double _fit = 0, _fromFit = 0, _toFit = 0;

  Controller3DViewMode _mode = Controller3DViewMode.overview;
  bool _userDragged = false;
  bool _dragging = false;
  ControllerButton? _hovered;
  String? _hoveredHood;

  /// Latest screen-space projected pins for hit-testing & floating labels.
  List<_ProjectedPin> _projectedPins = const [];
  final _buttonAnchors = <String, GlobalKey>{};
  Map<_ProjectedPin, Offset> _badges = const {};

  @override
  void initState() {
    super.initState();
    _cameraAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    )..addListener(_onCameraTick);

    _pulseAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );

    _mode = widget.cameraRequest.mode;
    _currentPose = _presetPose(_mode);
    _fit = widget.compact && _mode == Controller3DViewMode.overview ? 1 : 0;
    _beforePreview = null;
  }

  @override
  void didUpdateWidget(Controller3DViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      _cameraAnim.stop();
      _view = _fullView;
      _hovered = null;
      _hoveredHood = null;
      _mode = widget.cameraRequest.mode;
      _currentPose = _presetPose(_mode);
      _fit = widget.compact && _mode == Controller3DViewMode.overview ? 1 : 0;
      _beforePreview = null;
      _userDragged = false;
      return;
    }
    if (widget.compact) {
      if (widget.listPreview?.name != oldWidget.listPreview?.name) _previewRow();
      if (widget.pressGeneration != oldWidget.pressGeneration && !prefersReducedMotion(context)) {
        _pulseAnim.repeat(reverse: true, count: 2);
      }
      return;
    }
    if (widget.cameraRequest != oldWidget.cameraRequest) {
      _setPreset(widget.cameraRequest.mode);
    } else if (oldWidget.selectedButton?.name != widget.selectedButton?.name) {
      if (widget.selectedButton != null) {
        _focusButton(widget.selectedButton!.name);
      } else if (widget.unassignedIds != null && _mode == Controller3DViewMode.focusedButton) {
        // The newly assigned button just left the filtered list.
        _setPreset(Controller3DViewMode.overview);
      }
    }
  }

  @override
  void dispose() {
    _scene?.dispose();
    _cameraAnim.dispose();
    _pulseAnim.dispose();
    super.dispose();
  }

  void _onCameraTick() {
    if (_fromPose == null || _toPose == null) return;
    final t = Curves.easeOutCubic.transform(_cameraAnim.value);
    setState(() {
      _currentPose = t == 1 ? _toPose : CameraPose.lerp(_fromPose!, _toPose!, t);
      _fit = _fromFit + (_toFit - _fromFit) * t;
      _view = Rect.lerp(_fromView, _toView, t)!;
      if (t == 1 && widget.listPreview == null) _beforePreview = null;
    });
  }

  void _animateTo(CameraPose target, Controller3DViewMode mode) {
    _beforePreview = null;
    _hovered = null;
    _hoveredHood = null;
    _mode = mode;
    _userDragged = false;
    _fly(target, fit: widget.compact && mode == Controller3DViewMode.overview ? 1 : 0);
  }

  void _previewRow() {
    final anchor = widget.model.buttonsById[widget.listPreview?.name];
    const duration = Duration(milliseconds: 280);
    if (anchor == null) {
      final original = _beforePreview;
      if (original == null) return;
      _fly(original, fit: _mode == Controller3DViewMode.overview ? 1 : 0, duration: duration);
      return;
    }
    // Always derive the next preview from the same view so passing over
    // several rows in succession never compounds the zoom.
    if (_beforePreview == null) {
      _beforePreview = _cameraAnim.isAnimating ? _toPose : _currentPose;
      final size = _sceneSize;
      _visibleBeforePreview = {
        for (final pin in _projectedPins)
          if (pin.visible) pin.anchor.id: Offset(pin.screen.dx / size.width, pin.screen.dy / size.height),
      };
    }
    final point = _visibleBeforePreview[anchor.id];
    if (widget.model.modelName == 'zwift_ride' && anchor.group == 'drop') {
      // The orange rim is tappable from above, but the cap is under the bar.
      // Use the authored underside angle with room for the surrounding grip.
      _fly(anchor.camera.copyWith(dist: anchor.camera.dist * 1.35), fit: 0, duration: duration);
    } else if (point != null) {
      // Zoom the fitted projection, so resizing the card or using a smaller
      // controller doesn't change how much the preview enlarges the key.
      const center = Offset(.5, .5);
      final view = Rect.fromCenter(center: center + (center - point) * .38, width: 1.18, height: 1.18);
      _fly(_beforePreview!, fit: _mode == Controller3DViewMode.overview ? 1 : 0, duration: duration, view: view);
    } else {
      final target = anchor.camera.copyWith(dist: widget.model.overviewCamera.dist * .78);
      _fly(target, fit: 0, duration: duration);
    }
  }

  void _fly(
    CameraPose target, {
    required double fit,
    Duration duration = const Duration(milliseconds: 560),
    Rect view = _fullView,
  }) {
    _fromView = _view;
    _toView = view;
    _fromFit = _fit;
    _toFit = fit;
    _cameraAnim.duration = duration;
    if (prefersReducedMotion(context) || _currentPose == null) {
      if (widget.listPreview == null) _beforePreview = null;
      _view = view;
      _fit = fit;
      _cameraAnim.stop();
      setState(() {
        _fromPose = target;
        _toPose = target;
        _currentPose = target;
      });
      return;
    }
    _fromPose = _currentPose;
    _toPose = target;
    _cameraAnim.forward(from: 0);
  }

  void _focusButton(String buttonName) {
    final anchor = widget.model.buttonsById[buttonName];
    if (anchor == null) return;
    if (!prefersReducedMotion(context)) {
      _pulseAnim.repeat(reverse: true, count: 2);
    }
    // Leave room for the full rocker and the action caption on a side view.
    final distance = anchor.camera.dist * (anchor.group == 'paddle' ? 1.32 : 1.04);
    _animateTo(anchor.camera.copyWith(dist: distance), Controller3DViewMode.focusedButton);
  }

  CameraPose _presetPose(Controller3DViewMode mode) {
    final model = widget.model;
    return switch (mode) {
      Controller3DViewMode.leftHood => model.hoodCameras['left'] ?? model.overviewCamera,
      Controller3DViewMode.rightHood => model.hoodCameras['right'] ?? model.overviewCamera,
      Controller3DViewMode.overview => model.overviewCamera,
      Controller3DViewMode.focusedButton =>
        model.buttonsById[widget.selectedButton?.name]?.camera ?? model.overviewCamera,
    };
  }

  void _setPreset(Controller3DViewMode mode) {
    if (mode == Controller3DViewMode.focusedButton) {
      final sel = widget.selectedButton?.name;
      if (sel != null) _focusButton(sel);
    } else {
      _animateTo(_presetPose(mode), mode);
    }
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_currentPose == null) return;
    _cameraAnim.stop();
    _beforePreview = null;
    setState(() {
      _hovered = null;
      _hoveredHood = null;
      _dragging = true;
      _view = _fullView;
      _fit = widget.compact && _mode == Controller3DViewMode.overview ? 1 : 0;
      _userDragged = true;
      _currentPose = _currentPose!.copyWith(
        yaw: (_currentPose!.yaw - details.delta.dx * 0.48) % 360.0,
        pitch: (_currentPose!.pitch + details.delta.dy * 0.38).clamp(-55.0, 84.0),
      );
    });
  }

  void _finishDrag() {
    if (_dragging) setState(() => _dragging = false);
  }

  ControllerButton? _buttonAt(Offset local) {
    for (final badge in _badges.entries) {
      if ((badge.value - local).distance <= UnassignedBadge.radius) return _findAvailableButton(badge.key.anchor.id);
    }
    final hit = _scene?.buttonAt(widget.model, local);
    // A direct hit on the small orange cap wins over nearby touch targets.
    if (widget.model.modelName == 'zwift_ride' && hit != null && hit.startsWith('powerUp')) {
      return _findAvailableButton(hit);
    }
    _ProjectedPin? best;
    var bestDist = 28.0; // generous touch hit radius
    for (final pin in _projectedPins) {
      if (!pin.visible) continue;
      // Expanded Power Up targets must leave the neighboring shifters and paddle usable.
      if (hit != null && pin.anchor.id.startsWith('powerUp') && hit != pin.anchor.id) continue;
      final d = (pin.screen - local).distance;
      // Give the narrow lip some touch slop, without making the whole
      // housing a paddle. A direct hit still counts across a zoomed lip.
      if (pin.onEdge && d > 14 && hit != pin.anchor.id.replaceFirst('Outward', 'Inward')) continue;
      if (d < bestDist) {
        bestDist = d;
        best = pin;
      }
    }
    // Keep distinct pins on shared paddles. Beyond the minimum touch
    // radius, broad rocker faces can still be picked by their visible mesh.
    if (best != null) return _findAvailableButton(best.anchor.id);
    if (hit == null || !_projectedPins.any((pin) => pin.visible && pin.anchor.id == hit)) return null;
    return _findAvailableButton(hit);
  }

  // Use the visible shell, so the target follows the model through rotation
  // and resizing. The face buttons and assignment badges take precedence.
  ControllerButton? _rideHoodAt(Offset local) {
    if (widget.model.modelName != 'zwift_ride' || _mode == Controller3DViewMode.focusedButton) return null;
    final id = _scene?.partAt(widget.model, local)?.hoodPaddle;
    return id == null ? null : _findAvailableButton(id);
  }

  void _preview(Offset? local) {
    final button = local == null ? null : _buttonAt(local);
    final hood = button == null && local != null ? _rideHoodAt(local)?.name : null;
    if (_hovered == button && _hoveredHood == hood) return;
    setState(() {
      _hovered = button;
      _hoveredHood = hood;
    });
  }

  void _selectButton(ControllerButton button) {
    final anchor = _buttonAnchors[button.name]?.currentContext;
    widget.onButtonSelected(anchor ?? context, button);
  }

  void _onTapUp(TapUpDetails details) {
    final btn = _buttonAt(details.localPosition);
    if (btn != null) {
      _selectButton(btn);
      if (!widget.compact) _focusButton(btn.name);
    } else if (_rideHoodAt(details.localPosition) case final paddle?) {
      // On Ride, reveal the controls first. A tap on an actual button
      // in the close-up opens its assignment popup.
      if (!widget.compact) _selectButton(paddle);
      _focusButton(paddle.name);
    }
  }

  ControllerButton? _findAvailableButton(String name) {
    for (final b in widget.availableButtons) {
      if (b.name == name) return b;
    }
    return null;
  }

  /// The last drawn frame; rebuilt only when what it shows changes.
  ControllerInkScene? _scene;
  Size _sceneSize = Size.zero;
  Object? _sceneKey;
  Set<String>? _sceneUnassigned;

  ControllerInkScene _sceneFor(Size size, Rect? framing, bool dark) {
    final selectedId = (widget.listPreview ?? widget.selectedButton)?.name;
    final overviewFit = _fit;
    final moving = _dragging || _cameraAnim.isAnimating;
    final key = (
      widget.model,
      _currentPose,
      size,
      framing,
      selectedId,
      _hovered?.name,
      _hoveredHood,
      dark,
      overviewFit,
      _view,
      moving,
    );
    final cached = _scene;
    if (cached != null && _sceneKey == key && setEquals(_sceneUnassigned, widget.unassignedIds)) return cached;
    cached?.dispose();
    _sceneSize = size;
    _sceneKey = key;
    _sceneUnassigned = widget.unassignedIds;
    return _scene = ControllerInkScene.build(
      model: widget.model,
      pose: _currentPose!,
      size: size,
      framing: framing,
      selectedButtonId: selectedId,
      previewButtonId: _hovered?.name,
      previewHoodPaddle: _hoveredHood,
      overviewFit: overviewFit,
      moving: moving,
      recycle: cached,
      previewView: _view == _fullView ? null : _view,
      unassignedIds: widget.unassignedIds,
      isDark: dark,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = ControllerInkPalette.of(dark);
    final model = widget.model;

    return Container(
      key: const ValueKey('controller-3d-viewport'),
      height: widget.height,
      decoration: BoxDecoration(
        // Flat paper: the drawing carries no shading or gradients.
        color: widget.compact ? null : palette.paper,
        borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
        border: widget.compact ? null : Border.all(color: dark ? const Color(0xFF2A303B) : const Color(0xFFE3E7EE)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final bounds = constraints.biggest;
                final button = _hovered ?? widget.listPreview ?? widget.selectedButton;
                final edit = widget.onEditTrigger;
                final showCard = button != null && edit != null;
                final vertical = bounds.width < 720;
                final cardWidth = vertical
                    ? (bounds.width - 24).clamp(0.0, 360.0)
                    : (bounds.width * .28).clamp(252.0, 308.0);
                // Four accessible rows, plus the card's vertical padding.
                final slotHeight = (MediaQuery.textScalerOf(context).scale(14) * 1.5 + 12).clamp(44.0, 80.0);
                final cardHeight = (slotHeight * 4 + 12).clamp(0.0, (bounds.height - 100).clamp(0.0, double.infinity));
                var card = Rect.fromLTWH(
                  vertical ? (bounds.width - cardWidth) / 2 : 18,
                  vertical ? bounds.height - cardHeight - 12 : (bounds.height - cardHeight) / 2,
                  cardWidth,
                  cardHeight,
                );
                // Hover must leave the projection and hit targets under the pointer.
                // Only a pinned assignment reserves space in the camera frame.
                final reservedCard = widget.selectedButton != null && edit != null ? card : null;
                final framing = reservedCard == null
                    ? null
                    : Rect.fromLTRB(
                        vertical ? 0 : card.right + 18,
                        40,
                        bounds.width,
                        vertical ? card.top - 12 : bounds.height - 16,
                      );
                final selectedId = button?.name;
                final scene = _sceneFor(bounds, framing, dark);
                final pins = _projectButtonPins(
                  model,
                  _currentPose!,
                  bounds,
                  widget.selectedButton?.name,
                  scene,
                  reservedCard,
                );
                _projectedPins = pins;
                _badges = _placeBadges(pins, widget.unassignedIds, bounds, reservedCard);
                final selected = pins.where((p) => p.visible && p.anchor.id == selectedId).firstOrNull;
                if (reservedCard == null && selected != null && card.inflate(36).contains(selected.screen)) {
                  card = vertical
                      ? card.shift(Offset(0, 44 - card.top))
                      : card.shift(Offset(bounds.width - card.right - 18, 0));
                }
                final printed = const {'keypad', 'shifters', 'di2', 'sram_axs'}.contains(model.modelName);
                return Stack(
                  children: [
                    Positioned.fill(
                      child: MouseRegion(
                        cursor: _hovered == null && _hoveredHood == null
                            ? SystemMouseCursors.grab
                            : SystemMouseCursors.click,
                        onHover: (event) {
                          if (!_cameraAnim.isAnimating) _preview(event.localPosition);
                        },
                        onExit: (_) => _preview(null),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: widget.compact ? null : _onPanUpdate,
                          onHorizontalDragUpdate: widget.compact ? _onPanUpdate : null,
                          onHorizontalDragEnd: widget.compact ? (_) => _finishDrag() : null,
                          onHorizontalDragCancel: widget.compact ? _finishDrag : null,
                          onPanEnd: widget.compact ? null : (_) => _finishDrag(),
                          onPanCancel: widget.compact ? null : _finishDrag,
                          excludeFromSemantics: true,
                          onTapUp: _onTapUp,
                          child: Stack(
                            children: [
                              RepaintBoundary(
                                child: CustomPaint(size: bounds, painter: ControllerInkPainter(scene)),
                              ),
                              for (final pin in pins)
                                if (printed && pin.visible && pin.facing > .3) _buildPrintedLabel(pin, scene, palette),
                              for (final pin in pins)
                                if (pin.visible)
                                  if (_findAvailableButton(pin.anchor.id) case final button?)
                                    _buttonSemantics(context, button, pin),
                              if (selected != null) _buildFocus(context, selected, palette),
                              if (_badges.isNotEmpty) CustomPaint(size: bounds, painter: _BadgePointers(_badges)),
                              for (final badge in _badges.entries)
                                Positioned(
                                  left: badge.value.dx - UnassignedBadge.radius,
                                  top: badge.value.dy - UnassignedBadge.radius,
                                  child: UnassignedBadge(key: ValueKey('unassigned-${badge.key.anchor.id}')),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (showCard) ...[
                      if (selected != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: AssignmentLeader(
                                card,
                                selected.screen,
                                vertical,
                                palette.accent,
                                palette.paper,
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: card.left,
                        top: card.top,
                        width: card.width,
                        height: card.height,
                        child: ControllerAssignmentCard(
                          key: ValueKey('assignment-card-${button.name}'),
                          button: button,
                          keymap: widget.keymap!,
                          onEdit: edit,
                          onFocus: () => _focusButton(button.name),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          if (widget.compact && _hovered != null)
            Positioned(
              left: 4,
              right: 4,
              bottom: 4,
              child: IgnorePointer(
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: palette.pen, borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text(
                        widget.previewLabel!(_hovered!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.typography.xSmall.copyWith(color: palette.paper),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!widget.compact || _userDragged || _mode == Controller3DViewMode.focusedButton)
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 4,
                        children: [
                          _CameraPill(
                            label: context.i18n.guideOverview,
                            active: !_userDragged && _mode == Controller3DViewMode.overview,
                            onPressed: () => _setPreset(Controller3DViewMode.overview),
                          ),
                          if (!widget.compact && model.hoodCameras.containsKey('left'))
                            _CameraPill(
                              label: context.i18n.rideButtonsLeft,
                              active: !_userDragged && _mode == Controller3DViewMode.leftHood,
                              onPressed: () => _setPreset(Controller3DViewMode.leftHood),
                            ),
                          if (!widget.compact && model.hoodCameras.containsKey('right'))
                            _CameraPill(
                              label: context.i18n.rideButtonsRight,
                              active: !_userDragged && _mode == Controller3DViewMode.rightHood,
                              onPressed: () => _setPreset(Controller3DViewMode.rightHood),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (!widget.compact &&
                      widget.selectedButton != null &&
                      (_userDragged || _mode != Controller3DViewMode.focusedButton))
                    _CameraPill(
                      icon: LucideIcons.focus,
                      label: context.i18n.guideFocus,
                      active: true,
                      onPressed: () => _setPreset(Controller3DViewMode.focusedButton),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buttonSemantics(BuildContext context, ControllerButton button, _ProjectedPin pin) {
    final center = _badges[pin] ?? pin.screen;
    return Positioned(
      left: center.dx - 16,
      top: center.dy - 16,
      width: 32,
      height: 32,
      child: Semantics(
        key: _buttonAnchors.putIfAbsent(button.name, GlobalKey.new),
        button: true,
        container: true,
        label: context.i18n.a11yEditButtonMapping(button.displayName),
        value: _badges.containsKey(pin) ? context.i18n.guideUnassigned : null,
        onTap: () {
          _selectButton(button);
          if (!widget.compact) _focusButton(button.name);
        },
      ),
    );
  }

  /// Printed key numbers and shifter labels, inked like the drawing.
  Widget _buildPrintedLabel(_ProjectedPin pin, ControllerInkScene scene, ControllerInkPalette palette) {
    final tint = scene.tintOf(widget.model, pin.anchor.id);
    final color = tint == null
        ? palette.pen
        : tint.computeLuminance() > .45
        ? const Color(0xFF0E1116)
        : const Color(0xFFFFFFFF);
    return Positioned(
      left: pin.screen.dx - 13,
      top: pin.screen.dy - 9,
      width: 26,
      height: 18,
      child: IgnorePointer(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            pin.anchor.short,
            style: context.typography.caption.copyWith(color: color, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }

  /// A blue ring with white keylines, readable on paper and colored keys.
  Widget _buildFocus(BuildContext context, _ProjectedPin pin, ControllerInkPalette palette) {
    final reduced = prefersReducedMotion(context);
    return Positioned(
      key: ValueKey('controller-focus-${pin.anchor.id}'),
      left: pin.screen.dx - 30,
      top: pin.screen.dy - 30,
      width: 60,
      height: 60,
      child: IgnorePointer(
        child: Center(
          child: AnimatedBuilder(
            animation: _pulseAnim,
            builder: (_, _) {
              final d = reduced ? 42.0 : 40 + 6 * Curves.easeInOut.transform(_pulseAnim.value);
              return CustomPaint(
                size: Size.square(d),
                painter: _FocusRingPainter(palette.accent),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  final Color accent;

  _FocusRingPainter(this.accent);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 1;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    canvas.drawCircle(
      c,
      r,
      p
        ..color = const Color(0xFFFFFFFF)
        ..strokeWidth = 5,
    );
    canvas.drawCircle(
      c,
      r,
      p
        ..color = accent
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _FocusRingPainter old) => old.accent != accent;
}

BoxDecoration _chromeDecoration(bool dark, {required bool active}) => BoxDecoration(
  color: active
      ? (dark ? const Color(0xFF294475) : const Color(0xFFEDF3FF))
      : (dark ? const Color(0xFF20242C) : const Color(0xFFFFFFFF)),
  borderRadius: BorderRadius.circular(999),
  border: Border.all(
    color: active
        ? (dark ? const Color(0xFF3A5A94) : const Color(0xFFCCDCFF))
        : (dark ? const Color(0xFF343B49) : const Color(0xFFDFE3EB)),
  ),
);

class _CameraPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onPressed;

  const _CameraPill({
    required this.label,
    this.icon,
    required this.active,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = active
        ? (dark ? const Color(0xFFFFFFFF) : const Color(0xFF174ACA))
        : (dark ? const Color(0xFFFFFFFF) : const Color(0xFF252A34));
    return BkTappable(
      onPressed: onPressed,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: _chromeDecoration(dark, active: active),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (icon != null) Icon(icon, size: 12, color: fg),
            Text(
              label,
              style: context.typography.xSmall.copyWith(
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectedPin {
  final Button3DAnchor anchor;
  final Offset screen;
  final double depth;
  final double facing;
  final bool visible;
  final bool onEdge;

  const _ProjectedPin({
    required this.anchor,
    required this.screen,
    required this.depth,
    required this.facing,
    required this.visible,
    required this.onEdge,
  });
}

List<_ProjectedPin> _projectButtonPins(
  Controller3DModel model,
  CameraPose pose,
  Size size,
  String? selectedId,
  ControllerInkScene scene,
  Rect? card,
) {
  final frame = scene.frame;
  final out = <_ProjectedPin>[];
  for (final anchor in model.buttons) {
    final p = anchor.pos;
    final (sx, sy, cz) = frame.project(p.x, p.y, p.z);
    if (cz <= ControllerCameraFrame.near) continue;
    final toEye = (frame.eye - anchor.pos).normalized();
    final facing = anchor.normal.dot(toEye);
    final exposed = facing > 0.08 && scene.isVisible(sx, sy, cz, slack: .03);
    final edge = !exposed && anchor.group == 'paddle' ? scene.paddleEdge(model, anchor) : null;
    final powerUp = anchor.id.startsWith('powerUp') ? scene.powerUpCenter(model, anchor.id) : null;
    final screen = powerUp ?? edge ?? Offset(sx, sy);
    final visible =
        (exposed || edge != null || powerUp != null) &&
        (Offset.zero & size).deflate(12).contains(screen) &&
        !(card?.contains(screen) ?? false);
    out.add(
      _ProjectedPin(
        anchor: anchor,
        screen: screen,
        onEdge: edge != null,
        depth: cz,
        facing: facing,
        visible: visible,
      ),
    );
  }
  // Draw far pins first, selected pin last (on top)
  out.sort((a, b) {
    if (a.anchor.id == selectedId) return 1;
    if (b.anchor.id == selectedId) return -1;
    return b.depth.compareTo(a.depth);
  });
  return out;
}

/// Match the filter legend, keeping the hardware's own key colors and symbols.
class UnassignedBadge extends StatelessWidget {
  static const radius = 11.0;
  static const color = Color(0xFF007D72);
  final double size;

  const UnassignedBadge({super.key, this.size = 2 * radius});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(color: const Color(0xFFFFFFFF), width: size / 11),
        boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 3, offset: Offset(0, 1))],
      ),
      child: Center(
        child: Icon(LucideIcons.plus, size: size * .72, color: const Color(0xFFFFFFFF)),
      ),
    );
  }
}

class _BadgePointers extends CustomPainter {
  final Map<_ProjectedPin, Offset> badges;
  const _BadgePointers(this.badges);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (final badge in badges.entries) {
      final center = badge.value;
      final delta = badge.key.screen - center;
      final side = Offset(-delta.dy, delta.dx) * .28;
      path.addPolygon([center + side, center + delta * .72, center - side], true);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2,
    );
    canvas.drawPath(path, Paint()..color = UnassignedBadge.color);
  }

  @override
  bool shouldRepaint(_BadgePointers old) => old.badges != badges;
}

// Keep the badge beside its key, preferring gaps between nearby legends.
Map<_ProjectedPin, Offset> _placeBadges(List<_ProjectedPin> pins, Set<String>? ids, Size size, Rect? card) {
  if (ids == null || ids.isEmpty) return const {};
  const r = UnassignedBadge.radius;
  final area = (Offset.zero & size).deflate(r);
  final visible = pins.where((p) => p.visible).toList();
  final badges = <_ProjectedPin, Offset>{};
  for (final pin in visible) {
    if (!ids.contains(pin.anchor.id)) continue;
    var bestScore = double.negativeInfinity;
    Offset? best;
    for (final delta in const [
      Offset(15, -15),
      Offset(-15, -15),
      Offset(15, 15),
      Offset(-15, 15),
      Offset(0, -21),
      Offset(21, 0),
      Offset(-21, 0),
      Offset(0, 21),
    ]) {
      final center = pin.screen + delta;
      if (!area.contains(center) || center.dy < 40 + r || (card?.inflate(r).contains(center) ?? false)) continue;
      if (badges.values.any((other) => (other - center).distance < 2 * r)) continue;
      var score = 24.0;
      for (final other in visible) {
        if (other == pin) continue;
        final gap = (other.screen - center).distance;
        if (gap < score) score = gap;
      }
      if (score > bestScore) {
        bestScore = score;
        best = center;
      }
    }
    if (best != null) badges[pin] = best;
  }
  return badges;
}
