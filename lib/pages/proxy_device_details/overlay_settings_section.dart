import 'dart:async';
import 'dart:io' show Platform;

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/pages/proxy_device_details/real_bike_preset_sheet.dart';
import 'package:bike_control/services/overlay/ios_pip_controller.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/overlay/trainer_overlay_controller.dart';
import 'package:bike_control/services/overlay/trainer_overlay_service.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart' show LogLevel;
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The overlay's settings — the body of Settings → Overlay: the switch and,
/// while the overlay is on, the fields it shows; then what only some
/// platforms have (size on desktop and Android, opacity on desktop,
/// Picture-in-Picture on iOS, Android's draw-over permission, the Windows
/// fullscreen tip).
class OverlaySettingsSection extends StatefulWidget {
  final FitnessBikeDefinition definition;
  final ProxyDevice device;

  /// Told about every field switch, so a preview can follow them.
  final ValueChanged<Set<OverlayField>>? onFieldsChanged;

  /// Told when the overlay goes on or off.
  final ValueChanged<bool>? onEnabledChanged;

  const OverlaySettingsSection({
    super.key,
    required this.definition,
    required this.device,
    this.onFieldsChanged,
    this.onEnabledChanged,
  });

  @override
  State<OverlaySettingsSection> createState() => _OverlaySettingsSectionState();
}

class _OverlaySettingsSectionState extends State<OverlaySettingsSection> {
  late TrainerOverlayController _controller;
  late bool _enabled;
  late Set<OverlayField> _fields;
  late double _opacity;
  late double _scale;

  /// Saves the slider values a moment after the last change. shadcn's Slider
  /// can't be trusted to report the release ([Slider.onChangeEnd] fires on
  /// tap-down with the value under the finger and is skipped when the drag
  /// ends on the value it already has), so what is shown is what gets kept.
  Timer? _saveScale;
  Timer? _saveOpacity;
  static const _saveDelay = Duration(milliseconds: 300);
  bool _androidPermissionGranted = false;
  bool _pipCapable = false;
  bool _pipAutoDefault = false;
  bool? _pipPref;

  @override
  void initState() {
    super.initState();
    _controller = TrainerOverlayService.forCurrentPlatform();
    // Use the controller's live state as source of truth — the persisted flag
    // may be stale after a cold start where no overlay is actually showing.
    _enabled = _controller.isShowing.value;
    _fields = core.settings.getOverlayFields();
    _opacity = core.settings.getOverlayOpacity();
    _scale = core.settings.getOverlayScale();
    _controller.isShowing.addListener(_syncFromController);
    core.settings.overlayScaleListenable.addListener(_syncScale);
    // Whether the gears are "Like my bike" ones decides the chainring × cog hint.
    widget.definition.gearRatios.addListener(_syncGears);
    core.shiftingConfigs.addListener(_syncGears);
    _refreshAndroidPermission();
    _pipPref = core.settings.getOverlayUsePip();
    _loadPipCapability();
  }

  Future<void> _loadPipCapability() async {
    if (kIsWeb || !Platform.isIOS) return;
    final pip = IosPipController();
    final capable = await pip.isCapable();
    final auto = await pip.isSupported();
    if (!mounted) return;
    setState(() {
      _pipCapable = capable;
      _pipAutoDefault = auto;
    });
  }

  Future<void> _togglePip(bool v) async {
    await core.settings.setOverlayUsePip(v);
    if (mounted) setState(() => _pipPref = v);
    // Re-apply immediately if the overlay is already showing.
    if (_enabled) {
      await _controller.hide();
      final res = await _controller.show(
        widget.definition,
        _fields,
        liveDef: widget.device.liveFitnessBike,
      );
      if (mounted) setState(() => _enabled = res.ok);
    }
  }

  Future<void> _refreshAndroidPermission() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final granted = await FlutterOverlayWindow.isPermissionGranted();
    if (!mounted) return;
    setState(() => _androidPermissionGranted = granted);
  }

  @override
  void dispose() {
    _controller.isShowing.removeListener(_syncFromController);
    core.settings.overlayScaleListenable.removeListener(_syncScale);
    widget.definition.gearRatios.removeListener(_syncGears);
    core.shiftingConfigs.removeListener(_syncGears);
    // Keep a change still waiting for its save.
    if (_saveScale?.isActive ?? false) _persistScale();
    if (_saveOpacity?.isActive ?? false) _persistOpacity();
    _saveScale?.cancel();
    _saveOpacity?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(OverlaySettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.definition, widget.definition)) {
      oldWidget.definition.gearRatios.removeListener(_syncGears);
      widget.definition.gearRatios.addListener(_syncGears);
    }
  }

  void _syncGears() {
    if (mounted) setState(() {});
  }

  /// A size kept elsewhere (the desktop grip or window frame, the Android
  /// pinch) moves the slider too.
  void _syncScale() {
    if (!mounted) return;
    final v = core.settings.overlayScaleListenable.value;
    if (v != _scale) setState(() => _scale = v);
  }

  void _syncFromController() {
    if (!mounted) return;
    setState(() => _enabled = _controller.isShowing.value);
    widget.onEnabledChanged?.call(_enabled);
  }

  Future<void> _toggle(bool v) async {
    if (kIsWeb) return;
    if (v) {
      final res = await enableTrainerOverlay(widget.device);
      if (!mounted) return;
      // Permission state may have changed during show().
      _refreshAndroidPermission();
      if (res.ok) {
        setState(() => _enabled = true);
      } else {
        // Stay off and surface message.
        buildToast(level: LogLevel.LOGLEVEL_WARNING, title: res.riderMessage(AppLocalizations.of(context)));
        setState(() => _enabled = false);
      }
    } else {
      await _controller.hide();
      await core.settings.setOverlayEnabled(false);
      if (mounted) setState(() => _enabled = false);
    }
  }

  /// Live-preview as the user drags: update the on-screen % and fade the
  /// overlay window in real time, saved once the slider settles.
  void _previewOpacity(double v) {
    setState(() => _opacity = v);
    _controller.updateOpacity(v);
    _saveOpacity?.cancel();
    _saveOpacity = Timer(_saveDelay, _persistOpacity);
  }

  Future<void> _persistOpacity() async {
    try {
      await core.settings.setOverlayOpacity(_opacity);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.settings.opacity.save');
    }
  }

  /// Same pattern as opacity: the open overlay follows the drag, the size is
  /// saved once the slider settles.
  void _previewScale(double v) {
    setState(() => _scale = v);
    _controller.updateScale(v);
    _saveScale?.cancel();
    _saveScale = Timer(_saveDelay, _persistScale);
  }

  Future<void> _persistScale() async {
    try {
      await core.settings.setOverlayScale(_scale);
    } catch (e, s) {
      recordError(e, s, context: 'overlay.settings.scale.save');
    }
  }

  Future<void> _toggleField(OverlayField f, bool on) async {
    final next = {..._fields};
    if (on) {
      next.add(f);
    } else {
      next.remove(f);
    }
    await core.settings.setOverlayFields(next);
    _controller.updateFields(next);
    if (mounted) setState(() => _fields = next);
    widget.onFieldsChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isIos = !kIsWeb && Platform.isIOS;
    final isAndroid = HostPlatform.isAndroid;
    final isDesktop = HostPlatform.isMacOS || HostPlatform.isWindows || HostPlatform.isLinux;

    final platformRows = <Widget>[
      if (isIos && _pipCapable)
        BkGroupedRow(
          icon: LucideIcons.appWindow,
          title: l10n.overlayUsePip,
          subtitle: l10n.overlayUsePipSubtitle,
          trailing: Switch(value: _pipPref ?? _pipAutoDefault, onChanged: _togglePip),
          onPressed: () => _togglePip(!(_pipPref ?? _pipAutoDefault)),
        ),
      // The system sizes the iOS overlays (and the rider pinches PiP).
      if ((isDesktop || isAndroid) && _enabled)
        _sliderRow(
          icon: LucideIcons.scaling,
          title: l10n.overlaySize,
          subtitle: isAndroid ? l10n.overlaySizeSubtitleAndroid : l10n.overlaySizeSubtitleDesktop,
          slider: _percentSlider(
            key: const ValueKey('overlay-size-slider'),
            value: _scale,
            min: Settings.minOverlayScale,
            max: Settings.maxOverlayScale,
            // shadcn rounds the value itself to 1/divisions: 5% steps.
            divisions: 20,
            onChanged: _previewScale,
          ),
        ),
      if (isDesktop && _enabled)
        _sliderRow(
          icon: LucideIcons.blend,
          title: l10n.overlayOpacity,
          subtitle: l10n.overlayOpacitySubtitle,
          slider: _percentSlider(
            value: _opacity,
            min: Settings.minOverlayOpacity,
            max: 1.0,
            // shadcn rounds the value itself to 1/divisions: 5% steps.
            divisions: 20,
            onChanged: _previewOpacity,
          ),
        ),
      if (isAndroid && !_androidPermissionGranted) _androidPermissionRow(l10n),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 24,
      children: [
        BkGroupedSection(
          key: const ValueKey('overlay-main'),
          children: [
            BkGroupedRow(
              icon: LucideIcons.layers,
              title: l10n.overlayEnabled,
              subtitle: isIos ? l10n.overlayDisabledIos : l10n.overlaySectionSubtitle,
              trailing: Switch(value: _enabled, onChanged: _toggle),
              onPressed: () => _toggle(!_enabled),
            ),
            // The fields only matter while there is an overlay to show them.
            if (_enabled) ...[
              _fieldRow(OverlayField.power, l10n.overlayFieldPower),
              _fieldRow(
                OverlayField.wattsPerKg,
                l10n.overlayFieldWattsPerKg,
                subtitle: l10n.overlayFieldWattsPerKgHint(_formatKg(widget.definition.riderWeightKg.value)),
              ),
              _fieldRow(OverlayField.cadence, l10n.overlayFieldCadence),
              _fieldRow(OverlayField.ergTarget, l10n.overlayFieldErgTarget),
              _fieldRow(OverlayField.gearRatio, l10n.overlayFieldGearRatio),
              _fieldRow(OverlayField.controls, l10n.overlayFieldControls),
              ..._bikeGearRows(l10n),
            ],
          ],
        ),
        if (platformRows.isNotEmpty) BkGroupedSection(key: const ValueKey('overlay-platform'), children: platformRows),
        // A fullscreen game covers the overlay on Windows and on Linux desktops.
        if ((HostPlatform.isWindows || HostPlatform.isLinux) && _enabled) _tipCard(l10n.overlayWindowsTip),
      ],
    );
  }

  /// "Chainring × cog": only gears set up "Like my bike" have a chainring
  /// and cog, so the row says so, and while the gears ridden aren't those
  /// (never set up, or changed by hand since) it warns and offers the preset.
  List<Widget> _bikeGearRows(AppLocalizations l10n) {
    final preset = l10n.presetRealBike;
    final drivetrain = widget.device.activeShiftingConfig.bikeDrivetrain;
    final ridesOn = ridesOnBikeDrivetrain(widget.definition, drivetrain);
    return [
      _fieldRow(
        OverlayField.bikeGear,
        l10n.overlayFieldBikeGear,
        subtitle: ridesOn ? l10n.overlayFieldBikeGearHint(preset) : l10n.overlayFieldBikeGearInactive(preset),
      ),
      if (!ridesOn)
        BkGroupedRow(
          key: const ValueKey('overlay-bike-gear-set-up'),
          leading: const SizedBox(width: BkIconTile.defaultSize),
          title: l10n.overlayFieldBikeGearSetUp(preset),
          titleColor: Theme.of(context).colorScheme.primary,
          chevron: true,
          onPressed: () => showRealBikePresetSheet(context, definition: widget.definition, device: widget.device),
        ),
    ];
  }

  /// The rider weight as the Virtual Shifting settings show it: `75`, `72.5`.
  static String _formatKg(double kg) => kg == kg.roundToDouble() ? kg.toStringAsFixed(0) : kg.toStringAsFixed(1);

  /// One field of the overlay, indented under the switch it belongs to.
  Widget _fieldRow(OverlayField f, String label, {String? subtitle}) {
    final on = _fields.contains(f);
    return BkGroupedRow(
      leading: const SizedBox(width: BkIconTile.defaultSize),
      title: label,
      subtitle: subtitle,
      trailing: Switch(value: on, onChanged: (v) => _toggleField(f, v)),
      onPressed: () => _toggleField(f, !on),
    );
  }

  /// A row with its slider under the title, indented to the title.
  Widget _sliderRow({required IconData icon, required String title, required String subtitle, required Widget slider}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BkGroupedRow(icon: icon, title: title, subtitle: subtitle),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BkGroupedSection.inset + BkIconTile.defaultSize + BkGroupedRow.gap,
            0,
            BkGroupedSection.inset,
            12,
          ),
          child: slider,
        ),
      ],
    );
  }

  /// A slider with its value as a percentage beside it.
  Widget _percentSlider({
    Key? key,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Slider(
            key: key,
            value: SliderValue.single(value),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: (v) => onChanged(v.value),
          ),
        ),
        const Gap(12),
        SizedBox(
          width: 44,
          child: Text(
            '${(value * 100).round()}%',
            textAlign: TextAlign.end,
            style: context.typography.xSmall.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.mutedForeground,
            ),
          ),
        ),
      ],
    );
  }

  Widget _tipCard(String text) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.muted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.border),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.info, size: 16, color: cs.mutedForeground),
          const Gap(8),
          Expanded(
            child: Text(text, style: context.typography.xSmall.copyWith(color: cs.mutedForeground)),
          ),
        ],
      ),
    );
  }

  Widget _androidPermissionRow(AppLocalizations l10n) {
    return BkGroupedRow(
      icon: LucideIcons.shieldCheck,
      title: l10n.overlayGrantAndroidPermission,
      subtitle: l10n.overlayPermissionExplain,
      // Re-trigger via show(): the controller asks for permission first.
      onPressed: () => _toggle(true),
      chevron: true,
    );
  }
}
