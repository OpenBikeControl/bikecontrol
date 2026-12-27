import 'dart:math' as math;

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/help_assistant/assistant_entry.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/pages/home/home_page.dart' show chainProxy;
import 'package:bike_control/services/rides/ride_zones.dart';
import 'package:bike_control/services/zone_mode/zone_mode_config.dart';
import 'package:bike_control/services/zone_mode/zone_mode_controller.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/rides/ride_breakdown.dart' show powerZoneName;
import 'package:bike_control/widgets/rides/ride_zone_settings.dart' show RideFtpField;
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:bike_control/widgets/ui/bk_switch_row.dart';
import 'package:bike_control/widgets/ui/bk_tappable.dart';
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:bike_control/widgets/ui/pro_badge.dart';
import 'package:bike_control/widgets/ui/stepper_control.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/zone_mode/zone_band.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:prop/emulators/dircon_emulator.dart' show RetrofitMode;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Whether the trainer on Ride only passes the trainer app's traffic
/// through: BikeControl sends it nothing then, so it cannot hold a limit.
bool zoneModeBlockedByProxy() => chainProxy()?.retrofitMode.value == RetrofitMode.proxy;

/// Settings → Zone mode: SIM with a floor and a ceiling. App-wide, next to
/// FTP; Ride's ZONE segment and the virtual shifting settings lead here.
///
/// The page reads top to bottom as the rider decides: on or off, the range
/// (in watts, percent of FTP or one of the seven zones), when it steps in
/// and for how long, and whether it makes a sound.
class ZoneModeSettingsPage extends StatelessWidget {
  const ZoneModeSettingsPage({super.key, this.controller, this.proxyOnly});

  /// Defaults to `core.zoneMode`.
  final ZoneModeController? controller;

  /// Defaults to whether Ride's trainer is in proxy mode.
  final bool? proxyOnly;

  @override
  Widget build(BuildContext context) => AssistantScreen(
    screen: _assistantScreen,
    child: Builder(builder: _buildPage),
  );

  AssistantScreenContext _assistantScreen(BuildContext context) =>
      AssistantScreenContext(id: AssistantScreenId.zoneMode, name: AppLocalizations.of(context).zoneModeTitle);

  Widget _buildPage(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final zone = controller ?? core.zoneMode;
    final blocked = proxyOnly ?? zoneModeBlockedByProxy();
    return Scaffold(
      headers: [BkPageHeader(title: l.zoneModeTitle)],
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: BkPageColumn(
          child: ListenableBuilder(
            listenable: Listenable.merge([zone, core.rides.prefs]),
            builder: (context, _) {
              final config = zone.config;
              final range = zone.range;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: BkGroupedSection.inset),
                    child: Text(l.zoneModeIntro, style: context.typography.small.copyWith(color: cs.mutedForeground)),
                  ),
                  const Gap(20),
                  if (blocked) ...[
                    _Notice(key: const ValueKey('zone-proxy-notice'), text: l.zoneModeNeedsVirtualShifting),
                    const Gap(12),
                  ],
                  // Greyed out while BikeControl cannot send the trainer
                  // anything; the range below can still be set for later.
                  _Inert(
                    inert: blocked,
                    child: BkGroupedSection(
                      children: [
                        BkSwitchRow(
                          key: const ValueKey('zone-enabled'),
                          icon: LucideIcons.foldVertical,
                          title: l.zoneModeTitle,
                          subtitle: range == null
                              ? (config.unit.needsFtp && zone.ftpWatts == null ? l.zoneNeedsFtp : l.zoneNoRange)
                              : zoneRangeLabel(l, range),
                          value: config.enabled && range != null,
                          proOnly: true,
                          onToggle: () {
                            if (range == null) return;
                            zone.setEnabled(!config.enabled);
                          },
                        ),
                      ],
                    ),
                  ),
                  const Gap(24),
                  _RangeSection(zone: zone),
                  const Gap(24),
                  _TimingSection(zone: zone),
                  const Gap(24),
                  BkGroupedSection(
                    header: l.zoneGroupAlerts,
                    children: [
                      BkSwitchRow(
                        key: const ValueKey('zone-sound'),
                        icon: LucideIcons.volume2,
                        title: l.zoneSoundTitle,
                        subtitle: l.zoneSoundSubtitle,
                        value: config.sound,
                        onToggle: () => zone.update((c) => c.copyWith(sound: !c.sound)),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A quiet note on the muted fill with an info icon: secondary to the
/// controls it explains, so no outline and no warning colour.
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(LucideIcons.info, size: 16, color: cs.mutedForeground),
          ),
          const Gap(10),
          Expanded(
            child: Text(text, style: context.typography.small.copyWith(color: cs.foreground)),
          ),
        ],
      ),
    );
  }
}

/// [child], greyed and deaf to taps while [inert].
class _Inert extends StatelessWidget {
  const _Inert({required this.inert, required this.child});

  final bool inert;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: inert,
    child: Opacity(opacity: inert ? 0.5 : 1, child: child),
  );
}

/// "Zone mode ›" with what it is set to: Settings' row, next to FTP.
class ZoneModeLinkRow extends StatelessWidget {
  const ZoneModeLinkRow({super.key, required this.onOpen, this.controller});

  final VoidCallback onOpen;
  final ZoneModeController? controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final zone = controller ?? core.zoneMode;
    return ListenableBuilder(
      listenable: zone,
      builder: (context, _) {
        final range = zone.range;
        final on = zone.config.enabled && range != null;
        return BkGroupedRow(
          key: const ValueKey('settings-zone-mode'),
          icon: LucideIcons.foldVertical,
          title: l.zoneModeTitle,
          subtitle: range == null ? l.zoneModeRowSubtitle : zoneRangeLabel(l, range),
          badge: zone.proEnabled ? null : const ProBadge(),
          trailing: Text(on ? l.statusOn : l.statusOff),
          chevron: true,
          onPressed: onOpen,
        );
      },
    );
  }
}

/// Virtual shifting settings' way to Zone mode, under ERG: the one setting
/// there that is the rider's, not the trainer's.
class ZoneModeLinkSection extends StatelessWidget {
  const ZoneModeLinkSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return BkGroupedSection(
      key: const ValueKey('vs-zone-mode'),
      header: l.zoneModeTitle,
      footer: l.zoneModeLinkFooter,
      children: [
        ZoneModeLinkRow(onOpen: () => context.push(const ZoneModeSettingsPage())),
      ],
    );
  }
}

/// The range: a W | % FTP | Zone switch on the header line, then either a
/// floor and a ceiling (each with its own switch) or the seven zones to pick
/// from, and the band it comes to in watts.
class _RangeSection extends StatelessWidget {
  const _RangeSection({required this.zone});

  final ZoneModeController zone;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final config = zone.config;
    final ftp = zone.ftpWatts;
    final range = zone.range;
    final rows = <Widget>[
      // A percent or a zone means nothing without FTP: it is asked for right
      // here, in the row, rather than somewhere else in Settings.
      if (config.unit.needsFtp)
        BkGroupedRow(
          key: const ValueKey('zone-ftp'),
          icon: LucideIcons.zap,
          title: l.ridesFtpTitle,
          subtitle: ftp == null ? l.zoneFtpNeeded : l.zoneFtpUsed,
          trailing: const SizedBox(width: 120, child: RideFtpField()),
        ),
      ...switch (config.unit) {
        ZoneUnit.watts || ZoneUnit.ftpPercent => _limits(context),
        ZoneUnit.zone => _zones(context),
      },
      if (range != null)
        Padding(
          key: const ValueKey('zone-preview'),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: ZoneBand(range: range, powerW: null),
        ),
    ];
    return BkGroupedSection(
      key: const ValueKey('zone-range'),
      header: l.zoneGroupRange,
      headerTrailing: _UnitSwitch(
        value: config.unit,
        onChanged: (unit) => zone.update((c) => c.copyWith(unit: unit)),
      ),
      footer: config.unit == ZoneUnit.zone ? l.zoneZonesFooter : null,
      children: rows,
    );
  }

  /// Floor and ceiling, each a stepper beside its switch. A limit that is
  /// off keeps its number, dimmed, for when it comes back on.
  List<Widget> _limits(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = zone.config;
    final percent = c.unit == ZoneUnit.ftpPercent;
    final ftp = zone.ftpWatts;
    final bounds = percent ? ZoneModeConfig.percentRange : ZoneModeConfig.wattRange;
    final gap = percent ? ZoneModeConfig.minGapPct : ZoneModeConfig.minGapW;
    final floor = percent ? c.floorPct : c.floorW;
    final ceiling = percent ? c.ceilingPct : c.ceilingW;
    String format(double v) => percent ? '${v.round()} %' : '${v.round()} W';
    String? watts(int value) => percent && ftp != null ? '≈ ${(ftp * value / 100).round()} W' : null;

    Widget limit({
      required Key key,
      required IconData icon,
      required String title,
      required String hint,
      required bool on,
      required int value,
      required int min,
      required int max,
      required ValueChanged<int> onValue,
      required VoidCallback onToggle,
    }) {
      return BkGroupedRow(
        key: key,
        icon: icon,
        title: title,
        subtitle: on ? (watts(value) ?? hint) : l.statusOff,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            AnimatedOpacity(
              opacity: on ? 1 : 0.4,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !on,
                child: StepperControl(
                  value: value.toDouble(),
                  step: (percent ? ZoneModeConfig.percentStep : ZoneModeConfig.wattStep).toDouble(),
                  min: min.toDouble(),
                  max: max.toDouble(),
                  format: format,
                  onChanged: (v) => onValue(v.round()),
                ),
              ),
            ),
            // Only the switch turns a limit on or off: a near-miss on the
            // stepper beside it must not.
            Semantics(
              label: title,
              child: Switch(value: on, onChanged: (_) => onToggle()),
            ),
          ],
        ),
      );
    }

    return [
      limit(
        key: const ValueKey('zone-floor'),
        icon: LucideIcons.arrowUpFromLine,
        title: l.zoneFloorTitle,
        hint: l.zoneFloorHint,
        on: c.floorOn,
        value: floor,
        min: bounds.min,
        // The floor stays a step under the ceiling while both are on.
        max: c.ceilingOn ? math.max(bounds.min, ceiling - gap) : bounds.max,
        onValue: (v) => zone.update((c) => percent ? c.copyWith(floorPct: v) : c.copyWith(floorW: v)),
        onToggle: () => zone.update((c) => c.toggleFloor()),
      ),
      limit(
        key: const ValueKey('zone-ceiling'),
        icon: LucideIcons.arrowDownToLine,
        title: l.zoneCeilingTitle,
        hint: l.zoneCeilingHint,
        on: c.ceilingOn,
        value: ceiling,
        min: c.floorOn ? math.min(bounds.max, floor + gap) : bounds.min,
        max: bounds.max,
        onValue: (v) => zone.update((c) => percent ? c.copyWith(ceilingPct: v) : c.copyWith(ceilingW: v)),
        onToggle: () => zone.update((c) => c.toggleCeiling()),
      ),
    ];
  }

  /// The seven zones, one row each; the picked one wears a check. Without
  /// FTP the percent still says what each one is.
  List<Widget> _zones(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ftp = zone.ftpWatts;
    String span(int? from, int? to, String unit) => switch ((from, to)) {
      (final f?, final t?) => '$f–$t $unit',
      (final f?, null) => '> ${f - 1} $unit',
      (null, final t?) => '≤ $t $unit',
      _ => '',
    };
    return [
      for (final z in PowerZone.values)
        () {
          final p = powerZonePercents(z);
          final percents = span(p.floor, p.ceiling, '%');
          final w = ftp == null ? null : powerZoneWatts(z, ftp);
          final watts = w == null ? null : span(w.floor, w.ceiling, 'W');
          final picked = zone.config.zone == z;
          return BkGroupedRow(
            key: ValueKey('zone-pick-${z.name}'),
            leading: _ZoneNumber(number: z.index + 1, picked: picked),
            title: powerZoneName(z, l),
            subtitle: watts == null ? percents : '$percents · $watts',
            trailing: picked ? Icon(LucideIcons.check, size: 18, color: cs.primary) : null,
            onPressed: () {
              HapticFeedback.selectionClick();
              zone.update((c) => c.copyWith(zone: z));
            },
          );
        }(),
    ];
  }
}

/// "Z2" in the icon tile's place: the zone's number is how riders name it.
class _ZoneNumber extends StatelessWidget {
  const _ZoneNumber({required this.number, required this.picked});

  final int number;
  final bool picked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: picked ? cs.primary : cs.muted, borderRadius: BorderRadius.circular(8)),
      child: Text(
        'Z$number',
        style: BkNumerals.display(
          context.typography.base.fontSize ?? 16,
          color: picked ? cs.primaryForeground : cs.foreground,
        ),
      ),
    );
  }
}

/// When Zone mode steps in, and how long it holds a limit.
class _TimingSection extends StatelessWidget {
  const _TimingSection({required this.zone});

  final ZoneModeController zone;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = zone.config;
    String seconds(int s) => s < 60 || s % 60 != 0 ? '$s s' : '${s ~/ 60} min';
    Widget select(Key key, int value, List<int> choices, ValueChanged<int> onChanged) => Select<int>(
      key: key,
      value: value,
      popup: SelectPopup(
        items: SelectItemList(
          children: [for (final s in choices) SelectItemButton<int>(value: s, child: Text(seconds(s)))],
        ),
      ).call,
      itemBuilder: (context, s) => Text(seconds(s)),
      onChanged: (s) {
        if (s != null) onChanged(s);
      },
    );
    return BkGroupedSection(
      key: const ValueKey('zone-timing'),
      header: l.zoneGroupTiming,
      footer: l.zoneTimingFooter(ZoneModeTiming.pauseCadenceRpm, ZoneModeTiming.graceSeconds),
      children: [
        BkGroupedRow(
          icon: LucideIcons.timer,
          title: l.zoneTriggerTitle,
          subtitle: l.zoneTriggerSubtitle,
          trailing: select(
            const ValueKey('zone-trigger'),
            c.triggerSeconds,
            ZoneModeConfig.triggerChoices,
            (s) => zone.update((c) => c.copyWith(triggerSeconds: s)),
          ),
        ),
        BkGroupedRow(
          icon: LucideIcons.lock,
          title: l.zoneHoldTitle,
          subtitle: l.zoneHoldSubtitle,
          trailing: select(
            const ValueKey('zone-hold'),
            c.holdSeconds,
            ZoneModeConfig.holdChoices,
            (s) => zone.update((c) => c.copyWith(holdSeconds: s)),
          ),
        ),
      ],
    );
  }
}

/// W | % FTP | Zone: the SIM / ERG switch's track and segments at a size
/// that sits on a group header's line.
class _UnitSwitch extends StatelessWidget {
  const _UnitSwitch({required this.value, required this.onChanged});

  final ZoneUnit value;
  final ValueChanged<ZoneUnit> onChanged;

  static bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = AppLocalizations.of(context);
    final style = context.typography.xSmall.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.2);
    String label(ZoneUnit u) => switch (u) {
      ZoneUnit.watts => 'W',
      ZoneUnit.ftpPercent => l.zoneUnitFtpPercent,
      ZoneUnit.zone => l.zoneUnitZone,
    };
    return Semantics(
      label: l.zoneUnitLabel,
      container: true,
      explicitChildNodes: true,
      child: Container(
        height: _touch ? BkTouchTarget.minSize : 32,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final u in ZoneUnit.values)
              BkTappable(
                key: ValueKey('zone-unit-${u.name}'),
                onPressed: () {
                  if (u == value) return;
                  HapticFeedback.selectionClick();
                  onChanged(u);
                },
                label: label(u),
                selected: u == value,
                inMutuallyExclusiveGroup: true,
                excludeChildSemantics: true,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: u == value ? cs.primary : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    label(u),
                    style: style.copyWith(color: u == value ? cs.primaryForeground : cs.mutedForeground),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
