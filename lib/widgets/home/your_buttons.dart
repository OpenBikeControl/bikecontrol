import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/widgets/zwift_button_status.dart';
import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/steering_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/incline/manual_incline_device.dart';
import 'package:bike_control/pages/trainer_connection_settings.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/controller/controller_canvas.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_3d_viewport.dart';
import 'package:bike_control/widgets/controller/incline_section.dart';
import 'package:bike_control/widgets/controller/steering_gauge.dart';
import 'package:bike_control/widgets/controller/trigger_assignment_popup.dart';
import 'package:bike_control/widgets/keymap/hold_action_warning.dart';
import 'package:bike_control/widgets/keymap/mapping.dart';
import 'package:bike_control/widgets/ui/animated_button_widget.dart';
import 'package:bike_control/widgets/ui/app_theme.dart' show BkStatusColors;
import 'package:bike_control/utils/reduced_motion.dart';
import 'package:bike_control/widgets/ui/bk_motion.dart';
import 'package:bike_control/widgets/ui/bk_skeleton.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/button_widget.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart' show ValueListenable, defaultTargetPlatform;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The last press of one controller, and how many there have been, so the
/// same button pressed twice still counts as a new press. [trigger] is the
/// gesture it resolved to once known (null until then).
typedef ControllerPress = ({ControllerButton? button, int generation, ButtonTrigger? trigger});

/// A Ride section title with an optional link at its end ("Edit buttons ›").
class RideSectionHeader extends StatelessWidget {
  const RideSectionHeader({super.key, required this.title, this.linkLabel, this.onLink});

  final String title;
  final String? linkLabel;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final accent = bkAccentText(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Semantics(
            header: true,
            // Barlow Condensed caps, the brand's section voice.
            child: Text(
              title.toUpperCase(),
              style: BkNumerals.display(
                context.typography.x2Large.fontSize ?? 24,
                color: Theme.of(context).colorScheme.foreground,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ).copyWith(letterSpacing: 0.2),
            ),
          ),
          if (linkLabel != null && onLink != null)
            Button.ghost(
              style: ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8)),
              onPressed: onLink,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Flexible(
                    child: Text(
                      linkLabel!,
                      style: context.typography.small.copyWith(color: accent, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Icon(LucideIcons.chevronRight, size: 16, color: accent),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Whether [device] has anything for [controllerButtonsPicture] to draw: an
/// outline, buttons, or a steering angle. A SRAM derailleur has none until its
/// guided setup has heard its paddles.
bool hasButtonsPicture(BaseDevice device) =>
    device is SteeringDevice || device.controllerLayout != null || device.availableButtons.isNotEmpty;

bool _singleClickPod(BaseDevice device) => device is ZwiftClickV2LeftSide || device is ZwiftClickV2RightSide;

/// The controller's contour model or its fallback button layout. Tapping a
/// button opens its assignment. Null when there is nothing to draw (a SRAM
/// derailleur before its guided setup has found its paddles).
///
/// Shared by Ride's "Your buttons" and the controller cards on Devices.
Widget? controllerButtonsPicture({
  required BaseDevice device,
  required Keymap? keymap,
  required ValueListenable<ControllerPress> presses,
  required double buttonSize,
  required VoidCallback onUpdate,
  double? maxHeight,
  ControllerButton? listPreview,
  Widget? cornerBadge,
  bool dimmed = false,
}) {
  if (!hasButtonsPicture(device)) return null;

  Widget buttonFor(ControllerButton button) {
    return ValueListenableBuilder<ControllerPress>(
      key: ValueKey(button.name),
      valueListenable: presses,
      builder: (context, pressed, _) => AnimatedButtonWidget(
        button: button,
        pressGeneration: pressed.button?.name == button.name ? pressed.generation : 0,
        keymap: keymap,
        device: device,
        size: buttonSize,
        onUpdate: onUpdate,
      ),
    );
  }

  // An angle, not buttons: the live gauge and the two actions it drives.
  // Without an outline of its own the badge goes on the picture's corner.
  Widget decorated(Widget picture) => cornerBadge == null && !dimmed
      ? picture
      : Stack(
          children: [
            Opacity(opacity: dimmed ? 0.45 : 1, child: picture),
            if (cornerBadge != null) PositionedDirectional(top: 0, end: 0, child: cornerBadge),
          ],
        );

  if (device is SteeringDevice) {
    final steering = device as SteeringDevice;
    return decorated(
      SteeringGauge(
        angle: steering.steeringAngle,
        calibrated: steering.steeringCalibrated,
        connected: device.isConnected,
        threshold: steering.steeringThreshold,
        leftAction: steeringActionFor(keymap, steering.steerLeftButton),
        rightAction: steeringActionFor(keymap, steering.steerRightButton),
      ),
    );
  }
  Widget fallback() {
    final layout = device.controllerLayout;
    if (layout != null) {
      return ControllerCanvas(
        layout: layout,
        availableButtons: device.availableButtons,
        buttonBuilder: buttonFor,
        buttonSize: buttonSize,
        maxHeight: maxHeight,
        cornerBadge: cornerBadge,
        dimmed: dimmed,
      );
    }
    return decorated(Wrap(spacing: 9, runSpacing: 9, children: device.availableButtons.map(buttonFor).toList()));
  }

  final asset = Controller3DRegistry.assetFor(device);
  if (asset == null) return fallback();
  final ratio = switch (asset) {
    Controller3DRegistry.click when _singleClickPod(device) => 1.05,
    Controller3DRegistry.play => device is ZwiftPlay ? 1.35 : 2.15,
    Controller3DRegistry.zwiftRideMeshAsset => 1.65,
    _ => 1.85,
  };
  return _RideModel(
    key: ValueKey((asset, device.uniqueId, Object.hashAll(device.availableButtons))),
    device: device,
    builder: (context, snapshot) {
      if (snapshot.hasError) return fallback();
      final model = snapshot.data;
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight ?? 250),
          child: AspectRatio(
            key: const ValueKey('ride-model-area'),
            aspectRatio: ratio,
            child: decorated(
              model == null
                  ? const SizedBox.expand()
                  : ValueListenableBuilder<ControllerPress>(
                      valueListenable: presses,
                      builder: (context, press, _) => Controller3DViewport(
                        model: model,
                        availableButtons: device.availableButtons,
                        keymap: keymap,
                        selectedButton: press.button,
                        listPreview: listPreview,
                        pressGeneration: press.generation,
                        previewLabel: (button) {
                          final trigger = keymap == null ? null : mappingActiveTriggers(keymap, button).firstOrNull;
                          if (trigger == null) return '${button.plainName} · ${context.i18n.noActionAssigned}';
                          final action = keymap!.getKeyPair(button, trigger: trigger)!.actionLabel;
                          return [
                            button.plainName,
                            if (trigger != ButtonTrigger.singleClick) trigger.title,
                            action,
                          ].join(' · ');
                        },
                        onButtonSelected: (anchor, button) {
                          if (keymap == null) return;
                          showTriggerAssignmentPopup(
                            context: anchor,
                            device: device,
                            button: button,
                            keymap: keymap,
                            onUpdate: onUpdate,
                          );
                        },
                      ),
                    ),
            ),
          ),
        ),
      );
    },
  );
}

// Keep the model and its precomputed contours across home page rebuilds.
class _RideModel extends StatefulWidget {
  const _RideModel({super.key, required this.device, required this.builder});
  final BaseDevice device;
  final AsyncWidgetBuilder<Controller3DModel> builder;

  @override
  State<_RideModel> createState() => _RideModelState();
}

class _RideModelState extends State<_RideModel> {
  late final _model = Controller3DRegistry.loadFor(widget.device);

  @override
  Widget build(BuildContext context) => FutureBuilder(future: _model, builder: widget.builder);
}

/// The single-click action [button] sends, or null when it sends nothing.
String? _actionFor(Keymap? keymap, ControllerButton button, {ButtonTrigger trigger = ButtonTrigger.singleClick}) {
  final pair = keymap?.getKeyPair(button, trigger: trigger);
  if (pair == null || pair.hasNoAction) return null;
  final text = pair.toString();
  return text.isEmpty ? null : text;
}

bool get _touchPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => true,
  _ => false,
};

/// One controller on Ride: optionally its own header (when several are
/// connected), the hint, the picture and the last-press strip.
///
/// [wide] puts the picture on the left and the hint, strip and the list of
/// buttons on the right; without the room for that, [showButtonList] puts the
/// list under the picture.
///
/// [connecting] is the card of a remembered controller on its way back: the
/// same card, its picture faded under a slow shimmer and its name with
/// "Connecting…" where the hint goes — so when it connects nothing moves, the
/// picture just comes up to full strength.
///
/// [awayLabel] is the card of a remembered controller that is not here and
/// not on its way — asleep, or out of range: the same faded picture, without
/// the shimmer, and its name with the reason where the hint goes. The card
/// stays, so the rider still sees which controller it is and what its buttons
/// do, and it comes up to full strength in place when it wakes.
///
/// [setupNeed] is a controller that does nothing until the rider has set it up
/// or unlocked it (see [BaseDevice.setupNeed]): a warning above the picture
/// says so and [onSetup] leads into that setup, and the picture wears a
/// warning badge and stays faded, since its buttons do not work yet.
class ControllerButtonsCard extends StatefulWidget {
  const ControllerButtonsCard({
    super.key,
    required this.device,
    required this.keymap,
    required this.presses,
    required this.onUpdate,
    required this.onEdit,
    this.showDeviceHeader = false,
    this.statusInBanner = false,
    this.wide = false,
    this.showButtonList = false,
    this.connecting = false,
    this.awayLabel,
    this.setupNeed,
    this.onSetup,
  });

  final BaseDevice device;
  final Keymap? keymap;
  final ValueListenable<ControllerPress> presses;
  final VoidCallback onUpdate;
  final VoidCallback onEdit;
  final bool showDeviceHeader;
  final bool statusInBanner;
  final bool wide;
  final bool showButtonList;
  final bool connecting;
  final String? awayLabel;
  final DeviceSetupNeed? setupNeed;

  /// Not live: on its way back, or away.
  bool get _quiet => connecting || awayLabel != null;
  final VoidCallback? onSetup;

  /// Below this a list beside the picture would squeeze both; the list goes
  /// under it instead. The list gets 4/9 of the row: at 780 that is ~340 px,
  /// enough for an action like "Runterschalten" on one line — at the old 560
  /// (a portrait tablet) it was ~240 and every action broke mid-word.
  static const double sideBySideMinWidth = 780;

  @override
  State<ControllerButtonsCard> createState() => _ControllerButtonsCardState();

  Widget _build(BuildContext context, ControllerButton? preview, void Function(ControllerButton, bool) onHover) {
    final cs = Theme.of(context).colorScheme;
    final needsSetup = setupNeed != null;
    final rawPicture = controllerButtonsPicture(
      device: device,
      keymap: keymap,
      presses: presses,
      buttonSize: 52 / Theme.of(context).scaling,
      onUpdate: onUpdate,
      maxHeight: wide ? 260 : null,
      listPreview: preview,
      // On the outline itself, at full strength over the faded picture:
      // these buttons are not live yet.
      cornerBadge: needsSetup ? _SetupBadge(key: ValueKey('ride-setup-badge-${device.uniqueId}')) : null,
      dimmed: needsSetup,
    );
    // Faded while it connects, then up to full strength and a touch larger:
    // the pods and their badges arrive rather than appear.
    final duration = BkMotion.of(context);
    final picture = rawPicture == null
        ? null
        : AnimatedOpacity(
            key: const ValueKey('ride-buttons-picture'),
            opacity: _quiet ? 0.65 : 1,
            duration: duration,
            curve: BkMotion.curve,
            child: AnimatedScale(
              scale: _quiet ? 0.97 : 1,
              duration: duration,
              curve: BkMotion.curve,
              child: connecting ? BkShimmer(child: rawPicture) : rawPicture,
            ),
          );
    final zwift = device;
    final warning = statusInBanner
        ? null
        : zwift is ZwiftUnlock && zwift.showsButtonState && setupNeed != DeviceSetupNeed.setup
        ? ZwiftButtonStatus(
            key: ValueKey(
              setupNeed == DeviceSetupNeed.unlock
                  ? 'ride-setup-warning-${device.uniqueId}'
                  : 'ride-button-state-${device.uniqueId}',
            ),
            device: zwift,
            compact: true,
          )
        : setupNeed == null
        ? null
        : _SetupWarning(
            key: ValueKey('ride-setup-warning-${device.uniqueId}'),
            need: setupNeed!,
            onSetup: onSetup,
          );
    // A steering input has no buttons to tap, no presses to show and no
    // list of them: it says what it does and shows its angle.
    final steering = device is SteeringDevice;
    final canEdit = keymap != null && !steering;
    final hint = steering
        ? _steeringHint(context)
        : !needsSetup && canEdit && picture != null
        ? _hint(context, _touchPlatform ? context.i18n.rideTapButtonHint : context.i18n.rideClickButtonHint)
        : null;
    final strip = picture != null && !steering
        ? LastPressStrip(device: device, keymap: keymap, presses: presses, onUpdate: onUpdate)
        : null;
    final list = canEdit && (wide || showButtonList)
        ? _ButtonList(
            key: const ValueKey('ride-button-list'),
            onHover: onHover,
            device: device,
            keymap: keymap!,
            onUpdate: onUpdate,
          )
        : null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.card,
        borderRadius: BorderRadius.circular(16),
        boxShadow: bkCardShadow(context),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final Widget content;
          // A single pod needs much less width than a paired handlebar.
          // Keep the status line full width and at least 300 px for actions.
          if (picture != null &&
              list != null &&
              (_singleClickPod(device) || device is ZwiftPlay) &&
              constraints.maxWidth >= 540) {
            content = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?hint,
                const Gap(8),
                Row(
                  children: [
                    SizedBox(width: (constraints.maxWidth - 316).clamp(0.0, 260.0), child: picture),
                    const Gap(16),
                    Expanded(child: list),
                  ],
                ),
                if (strip != null) ...[const Gap(8), strip],
              ],
            );
          } else if (wide && !steering && picture != null && constraints.maxWidth >= sideBySideMinWidth) {
            content = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: picture),
                const Gap(16),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?hint,
                      if (strip != null) ...[const Gap(8), strip],
                      if (list != null) ...[const Gap(8), list],
                    ],
                  ),
                ),
              ],
            );
          } else {
            content = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hint != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: hint),
                if (picture != null) ...[const Gap(8), picture],
                if (device case final ManualInclineDevice incline when !_quiet) ...[
                  const Gap(8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InclineRideReadout(key: const ValueKey('ride-incline-readout'), device: incline),
                  ),
                ],
                if (strip != null) ...[const Gap(8), strip],
                if (list != null && picture != null) ...[
                  const Gap(8),
                  Divider(height: 1, color: cs.border),
                  const Gap(4),
                  list,
                ],
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showDeviceHeader) ...[_DeviceHeader(device: device, onEdit: onEdit), const Gap(4)],
              if (warning != null) ...[warning, const Gap(8)],
              content,
            ],
          );
        },
      ),
    );
  }

  /// "Turn your handlebar to steer." and, for an input that drifts (phone
  /// steering), a one-tap Recalibrate at its end.
  Widget _steeringHint(BuildContext context) {
    final hint = _hint(context, context.i18n.steeringRideHint);
    final steering = device;
    if (_quiet || steering is! RecalibratableSteering || steering is! SteeringDevice) return hint;
    // On the hint's first line: a wrapped hint must not push it to the middle.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(child: hint),
        ValueListenableBuilder<bool>(
          valueListenable: (steering as SteeringDevice).steeringCalibrated,
          builder: (context, calibrated, _) => BkTouchTarget(
            child: Button.ghost(
              key: const ValueKey('ride-steering-recalibrate'),
              style: ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8)),
              onPressed: calibrated ? (steering as RecalibratableSteering).recalibrate : null,
              child: Text(
                context.i18n.steeringRecalibrate,
                style: context.typography.small.copyWith(
                  color: calibrated ? bkAccentText(context) : Theme.of(context).colorScheme.mutedForeground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// "Tap a button to change what it does." — or, while connecting or away,
  /// "Connecting…" or why it is away in the same slot (after the
  /// controller's name when no header names it), at the hint's height
  /// either way.
  Widget _hint(BuildContext context, String hint) {
    final cs = Theme.of(context).colorScheme;
    final style = context.typography.small.copyWith(color: cs.mutedForeground);
    final text = Text(hint, style: style);
    final Widget slot = _quiet
        ? Stack(
            children: [
              // Holds the hint's height, so the swap moves nothing.
              Visibility(visible: false, maintainSize: true, maintainAnimation: true, maintainState: true, child: text),
              Text(
                // The name only where no header above already says it.
                showDeviceHeader
                    ? awayLabel ?? context.i18n.chainStatusConnecting
                    : '${device.displayName(context)} · ${awayLabel ?? context.i18n.chainStatusConnecting}',
                key: ValueKey(awayLabel == null ? 'ride-buttons-connecting' : 'ride-buttons-away'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ],
          )
        : text;
    if (prefersReducedMotion(context)) return slot;
    return AnimatedSwitcher(
      duration: BkMotion.standard,
      switchInCurve: BkMotion.curve,
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.topStart,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey((connecting, awayLabel)), child: slot),
    );
  }
}

class _ControllerButtonsCardState extends State<ControllerButtonsCard> {
  ControllerButton? _preview;

  @override
  void didUpdateWidget(ControllerButtonsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.device != oldWidget.device || widget.keymap == null || !(widget.wide || widget.showButtonList)) {
      _preview = null;
    }
  }

  void _onHover(ControllerButton button, bool entered) {
    if (!entered && _preview != button) return;
    setState(() => _preview = entered ? button : null);
  }

  @override
  Widget build(BuildContext context) => widget._build(context, _preview, _onHover);
}

/// "Setup needed · Set up ›" or "Device is currently locked · Unlock now ›" at
/// the top of a controller's card: what stands between the rider and these
/// buttons, and the way into it.
class _SetupWarning extends StatelessWidget {
  const _SetupWarning({super.key, required this.need, this.onSetup});

  final DeviceSetupNeed need;
  final VoidCallback? onSetup;

  @override
  Widget build(BuildContext context) {
    final l = context.i18n;
    final status = BkStatusColors.of(context);
    final accent = bkAccentText(context);
    final (message, action) = switch (need) {
      DeviceSetupNeed.setup => (l.onboardingSetupNeeded, l.chainSetUp),
      DeviceSetupNeed.unlock => (l.rideControllerLocked, l.unlock_unlockNow),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: status.warningWash, borderRadius: BorderRadius.circular(10)),
      child: BkTouchTarget(
        child: Button.ghost(
          style: ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
          onPressed: onSetup,
          child: Row(
            children: [
              Icon(LucideIcons.triangleAlert, size: 18, color: status.warning),
              const Gap(8),
              Expanded(
                child: Text(
                  message,
                  style: context.typography.small.copyWith(
                    color: Theme.of(context).colorScheme.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onSetup != null) ...[
                const Gap(8),
                Text(
                  action,
                  style: context.typography.small.copyWith(color: accent, fontWeight: FontWeight.w600),
                ),
                Icon(LucideIcons.chevronRight, size: 16, color: accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The warning on a not-yet-working controller's picture.
class _SetupBadge extends StatelessWidget {
  const _SetupBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final status = BkStatusColors.of(context);
    return ExcludeSemantics(
      // The warning row above says it in words; this is the same news on the
      // outline, for the eye.
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: status.warningWash, shape: BoxShape.circle),
        child: Icon(LucideIcons.triangleAlert, size: 20, color: status.warning),
      ),
    );
  }
}

/// Name, battery and Edit, for a controller that shares Ride with others.
class _DeviceHeader extends StatelessWidget {
  const _DeviceHeader({required this.device, required this.onEdit});

  final BaseDevice device;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final battery = device is BluetoothDevice ? (device as BluetoothDevice).batteryLevel : null;
    return Row(
      children: [
        const Gap(4),
        Icon(device.icon, size: 18, color: cs.foreground),
        const Gap(8),
        Expanded(
          child: Text(
            device.displayName(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        if (battery != null) ...[
          Icon(
            battery < 20 ? LucideIcons.batteryWarning : LucideIcons.batteryMedium,
            size: 16,
            color: battery < 20 ? cs.destructive : cs.mutedForeground,
          ),
          const Gap(4),
          Text('$battery%', style: context.typography.xSmall.copyWith(color: cs.mutedForeground)),
        ],
        Button.ghost(
          onPressed: onEdit,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.i18n.chainEdit,
                style: context.typography.small.copyWith(color: bkAccentText(context), fontWeight: FontWeight.w600),
              ),
              Icon(LucideIcons.chevronRight, size: 16, color: bkAccentText(context)),
            ],
          ),
        ),
      ],
    );
  }
}

/// "Plus → Shift Up · Change": what the controller last sent,
/// and a way to change it. Hidden until the first press.
///
/// Rebuilds on its own notifier only, so a press never rebuilds Ride.
class LastPressStrip extends StatelessWidget {
  const LastPressStrip({
    super.key,
    required this.device,
    required this.keymap,
    required this.presses,
    required this.onUpdate,
  });

  final BaseDevice device;
  final Keymap? keymap;
  final ValueListenable<ControllerPress> presses;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ControllerPress>(
      valueListenable: presses,
      builder: (context, pressed, _) {
        final button = pressed.button;
        if (button == null) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        // The action of the gesture that ran; until it is known (a double
        // click or long press is still being told apart), the single click's.
        final action = _actionFor(keymap, button, trigger: pressed.trigger ?? ButtonTrigger.singleClick);
        // Its single click is an action that only works while held.
        final holdOnClick = keymap?.getKeyPair(button, trigger: ButtonTrigger.singleClick)?.holdActionOnClick == true;
        final muted = context.typography.small.copyWith(color: cs.mutedForeground);
        return Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.only(left: 10, right: 2, top: 4, bottom: 4),
          decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              ExcludeSemantics(child: ButtonWidget(button: button, size: 24)),
              const Gap(8),
              Expanded(
                // The action never breaks mid-phrase: it follows on the same
                // line when it fits, else whole on the next one.
                child: Semantics(
                  liveRegion: true,
                  child: MergeSemantics(
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 2,
                      children: [
                        // The button by name only: the glyph beside it and
                        // the arrow already say it was just pressed, and the
                        // words cost the action its line on a phone.
                        Text(
                          // Its card names the controller already: no id here.
                          action != null ? '${button.plainName} →' : button.plainName,
                          key: const ValueKey('last-press-lead'),
                          style: muted,
                          // A long button name in a narrow column (an iPad
                          // in portrait) wraps once rather than losing its end.
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (action != null)
                          Text(
                            action,
                            style: muted.copyWith(color: cs.foreground, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (holdOnClick)
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: HoldActionMarker(announce: true),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (keymap != null)
                Builder(
                  builder: (context) => BkTouchTarget(
                    child: Button.ghost(
                      onPressed: () => showTriggerAssignmentPopup(
                        context: context,
                        device: device,
                        button: button,
                        keymap: keymap!,
                        onUpdate: onUpdate,
                      ),
                      child: Text(
                        context.i18n.rideChange,
                        style: context.typography.small.copyWith(
                          color: bkAccentText(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// What each button does, grouped by gesture: the single clicks first, then
/// a small heading for double click and long press, said once rather than on
/// every line. A line is the button's glyph — the pods above say which button
/// that is — and its action, wrapping between words at full width. Buttons
/// that do nothing fold into one line of glyphs at the end. Every line, and
/// every glyph in that last one, opens the button's assignment.
class _ButtonList extends StatelessWidget {
  const _ButtonList({
    super.key,
    required this.device,
    required this.keymap,
    required this.onHover,
    required this.onUpdate,
  });

  final void Function(ControllerButton, bool) onHover;
  final BaseDevice device;
  final Keymap keymap;
  final VoidCallback onUpdate;

  void _edit(BuildContext context, ControllerButton button) => showTriggerAssignmentPopup(
    context: context,
    device: device,
    button: button,
    keymap: keymap,
    onUpdate: onUpdate,
  );

  @override
  Widget build(BuildContext context) {
    final buttons = device.availableButtons.distinctBy((b) => b.name).toList();
    final controller = device;
    if (controller is! ZwiftRide || _singleClickPod(controller)) return _list(context, buttons);
    // Use physical positions. Both navigation arrows are on the left hood.
    final positions = controller.controllerLayout.positions;
    if (!buttons.every(positions.containsKey)) return _list(context, buttons);
    final left = buttons.where((b) => positions[b]!.dx < .5).toSet();
    if (left.isEmpty || left.length == buttons.length) return _list(context, buttons);
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelWidth = MediaQuery.textScalerOf(context).scale(14) * 12;
        final split = constraints.maxWidth >= 2 * (44 + labelWidth) + 16;
        return _list(context, buttons, left: split ? left : null);
      },
    );
  }

  Widget _list(BuildContext context, List<ControllerButton> buttons, {Set<ControllerButton>? left}) {
    final cs = Theme.of(context).colorScheme;
    final typography = context.typography;
    Widget columns(Widget first, Widget second) => Row(
      textDirection: TextDirection.ltr,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const Gap(16),
        Expanded(child: second),
      ],
    );
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: typography.xSmall.copyWith(color: cs.mutedForeground, fontWeight: FontWeight.w600),
        ),
      ),
    );
    final activeOf = {for (final b in buttons) b: mappingActiveTriggers(keymap, b)};
    KeyPair? pairOf(ControllerButton button, ButtonTrigger trigger) => keymap.getKeyPair(button, trigger: trigger);
    // An action no connection method that's on can carry: a dash on its line
    // and one note above them all, not the same sentence on every line.
    final anyWaits = buttons.any(
      (b) => activeOf[b]!.any((trigger) => pairOf(b, trigger)?.waitsForConnectionMethod ?? false),
    );
    final idle = buttons.where((b) => activeOf[b]!.isEmpty).toList();
    // A button's first line (or its glyph among the idle ones) carries the
    // plain key, so every button is found by one.
    final keyed = <String>{};
    Key keyFor(ControllerButton button, ButtonTrigger trigger) => ValueKey(
      keyed.add(button.name) ? 'ride-button-row-${button.name}' : 'ride-button-row-${button.name}-${trigger.name}',
    );

    final children = <Widget>[
      if (anyWaits) _WaitsNote(onUpdate: onUpdate),
      if (left != null) columns(heading(context.i18n.rideButtonsLeft), heading(context.i18n.rideButtonsRight)),
    ];
    for (final trigger in ButtonTrigger.values) {
      final group = buttons.where((b) => activeOf[b]!.contains(trigger)).toList();
      if (group.isEmpty) continue;
      // A single click is what a button does unless told otherwise: no heading.
      if (trigger != ButtonTrigger.singleClick) {
        children.add(
          Padding(
            key: ValueKey('ride-button-group-${trigger.name}'),
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 2),
            child: Semantics(
              header: true,
              child: Text(
                trigger.title,
                style: typography.xSmall.copyWith(color: cs.mutedForeground, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        );
      }
      Widget row(ControllerButton button) {
        final pair = pairOf(button, trigger);
        final label = pair == null || pair.waitsForConnectionMethod || pair.doesNothingInTrainerApp
            ? null
            : pair.actionLabel;
        final action = (label == null || label.isEmpty) ? '–' : label;
        return Builder(
          key: keyFor(button, trigger),
          builder: (context) => BkTappable(
            onPressed: () => _edit(context, button),
            onHover: (entered) => onHover(button, entered),
            // The name is not shown — the glyph says which button — but spoken.
            label: context.i18n.a11yEditButtonMapping(
              trigger == ButtonTrigger.singleClick ? button.plainName : '${button.plainName}, ${trigger.title}',
            ),
            excludeChildSemantics: true,
            borderRadius: BorderRadius.circular(8),
            // The cards' hover and pressed washes: the line opens its
            // assignment, and nothing else said it could be tapped.
            wash: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  children: [
                    ButtonWidget(button: button, size: 22),
                    const Gap(10),
                    Expanded(
                      child: Text(action, style: typography.small.copyWith(color: cs.foreground, height: 1.35)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      if (left == null) {
        children.addAll(group.map(row));
      } else {
        Widget side(bool isLeft) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: group.where((button) => left.contains(button) == isLeft).map(row).toList(),
        );
        children.add(columns(side(true), side(false)));
      }
    }
    if (idle.isNotEmpty) {
      final label = Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: Text(
          context.i18n.noActionAssigned,
          style: typography.xSmall.copyWith(color: cs.mutedForeground),
        ),
      );
      Widget glyphs(Iterable<ControllerButton> group) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 2,
        children: [
          if (left == null) label,
          for (final button in group)
            Builder(
              key: ValueKey('ride-button-row-${button.name}'),
              builder: (context) => BkTappable(
                onPressed: () => _edit(context, button),
                onHover: (entered) => onHover(button, entered),
                label: context.i18n.a11yEditButtonMapping(button.plainName),
                excludeChildSemantics: true,
                borderRadius: BorderRadius.circular(999),
                wash: true,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  // Quieter than the ones that do something.
                  child: Opacity(opacity: 0.7, child: ButtonWidget(button: button, size: 22)),
                ),
              ),
            ),
        ],
      );
      children.add(
        Padding(
          key: const ValueKey('ride-button-list-idle'),
          padding: EdgeInsets.fromLTRB(6, children.isEmpty ? 0 : 8, 6, 0),
          child: left == null
              ? glyphs(idle)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    label,
                    columns(glyphs(idle.where(left.contains)), glyphs(idle.where((b) => !left.contains(b)))),
                  ],
                ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

/// "Buttons marked – need a connection method · Open connection settings":
/// said once above the list, for every row whose action waits for one.
class _WaitsNote extends StatelessWidget {
  const _WaitsNote({required this.onUpdate});

  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('ride-button-list-waits-note'),
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            context.i18n.rideButtonsWaitForConnection,
            style: context.typography.small.copyWith(color: cs.mutedForeground),
          ),
          BkTouchTarget(
            child: Button.ghost(
              key: const ValueKey('ride-button-list-open-connections'),
              style: ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8)),
              onPressed: () async {
                await context.push(const TrainerConnectionSettingsPage());
                onUpdate();
              },
              child: Text(
                context.i18n.openConnectionSettings,
                style: context.typography.small.copyWith(color: bkAccentText(context), fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
