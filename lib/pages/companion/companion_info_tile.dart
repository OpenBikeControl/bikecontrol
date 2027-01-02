import 'dart:math' as math;

import 'package:bike_control/utils/erg_power_stepping.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/pages/companion/companion_layout.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/services/rides/ride_format.dart';
import 'package:bike_control/services/rides/ride_zones.dart';
import 'package:bike_control/services/workout/workout_recorder.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/units.dart';
import 'package:bike_control/utils/gear_readout.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The name a ride-data tile goes by in the add list.
String companionTileName(AppLocalizations l, CompanionTileKind kind) => switch (kind) {
  CompanionTileKind.action || CompanionTileKind.music => '',
  CompanionTileKind.gear => l.rideGear,
  CompanionTileKind.power => l.sensorQuantityPower,
  CompanionTileKind.cadence => l.sensorQuantityCadence,
  CompanionTileKind.ratio => l.rideRatio,
  CompanionTileKind.ergTarget => l.overlayFieldErgTarget,
  CompanionTileKind.mode => l.companionTileMode,
  CompanionTileKind.rideCard => l.companionTileRideCard,
  CompanionTileKind.heartRate => l.sensorQuantityHeartRate,
  CompanionTileKind.speed => l.sensorQuantitySpeed,
  CompanionTileKind.rideTime => l.miniWorkoutSummaryDuration,
  CompanionTileKind.distance => l.miniWorkoutSummaryDistance,
  CompanionTileKind.avgPower => l.miniWorkoutSummaryAvgPower,
};

IconData companionTileIcon(CompanionTileKind kind) => switch (kind) {
  CompanionTileKind.action => LucideIcons.squareMousePointer,
  CompanionTileKind.gear => LucideIcons.cog,
  CompanionTileKind.power => LucideIcons.zap,
  CompanionTileKind.cadence => LucideIcons.rotateCw,
  CompanionTileKind.ratio => LucideIcons.chartSpline,
  CompanionTileKind.ergTarget => LucideIcons.target,
  CompanionTileKind.mode => LucideIcons.toggleLeft,
  CompanionTileKind.rideCard => LucideIcons.panelTop,
  CompanionTileKind.music => LucideIcons.music,
  CompanionTileKind.heartRate => LucideIcons.heart,
  CompanionTileKind.speed => LucideIcons.gauge,
  CompanionTileKind.rideTime => LucideIcons.timer,
  CompanionTileKind.distance => LucideIcons.route,
  CompanionTileKind.avgPower => LucideIcons.chartNoAxesColumn,
};

/// The tiles read from the ride being recorded rather than the trainer.
const _fromRecording = {CompanionTileKind.rideTime, CompanionTileKind.distance, CompanionTileKind.avgPower};

/// A ride-data tile: one reading of [definition], its label above and the
/// value as big as the tile allows. Nothing on it can be tapped. With no
/// virtual shifting session it shows "--".
class CompanionInfoTile extends StatelessWidget {
  const CompanionInfoTile({
    super.key,
    required this.kind,
    required this.definition,
    this.recorder,
    this.merged = false,
  });

  final CompanionTileKind kind;

  /// On a card shared with its neighbours ([card]), so without its own.
  final bool merged;

  /// The background [kind]'s tile draws, for merging neighbours on one card:
  /// the plain card, or null for a tile with a look of its own — the ride
  /// card, and power or heart rate once a set FTP or max heart rate gives
  /// them a zone colour.
  static Object? surfaceOf(CompanionTileKind kind) {
    final prefs = core.rides.prefs;
    return switch (kind) {
      CompanionTileKind.action || CompanionTileKind.music || CompanionTileKind.rideCard => null,
      CompanionTileKind.power when (prefs.ftpWatts ?? 0) > 0 => null,
      CompanionTileKind.heartRate when (prefs.maxHeartRateBpm ?? 0) > 0 => null,
      _ => _plainCard,
    };
  }

  static const _plainCard = 'card';

  /// The least height a reading gets under its label before it moves beside
  /// it.
  static const double _minStackedReading = 28;

  /// The least width a reading beside its label keeps before the label is
  /// shortened.
  static const double _minInlineReadingWidth = 56;

  /// The card a tile sits on, alone or shared by a merged group; [tint] is a
  /// zone colour washed into it.
  static Widget card(BuildContext context, {Color? tint, Widget? child}) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint == null ? cs.card : Color.lerp(cs.card, tint, dark ? 0.24 : 0.16),
        borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
        boxShadow: bkCardShadow(context),
      ),
      child: child,
    );
  }

  final FitnessBikeDefinition? definition;

  /// Where time, distance and average power come from; the app's ride
  /// recorder unless a test gives one.
  final WorkoutRecorder? recorder;

  @override
  Widget build(BuildContext context) {
    final def = definition;
    if (kind == CompanionTileKind.rideCard) {
      return def == null ? _frame(context, companionTileName(context.l, kind), '--') : _RideCard(definition: def);
    }
    if (_fromRecording.contains(kind)) {
      final rec = recorder ?? core.rides.recorder;
      return AnimatedBuilder(
        animation: Listenable.merge([rec.elapsed, rec.live]),
        builder: (context, _) => _frame(context, companionTileName(context.l, kind), _recorded(context, rec)),
      );
    }
    if (def == null) return _frame(context, _label(context, null), '--');
    if (kind == CompanionTileKind.power || kind == CompanionTileKind.heartRate) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          core.rides.prefs,
          kind == CompanionTileKind.power ? def.powerW : def.heartRateBpm,
        ]),
        builder: (context, _) => _frame(context, _label(context, def), _value(context, def), zone: _zone(def)),
      );
    }
    return AnimatedBuilder(
      animation: Listenable.merge([
        def.currentGear,
        def.trainerMode,
        def.ergTargetPower,
        def.powerW,
        def.cadenceRpm,
        def.gearRatio,
        def.frontRing,
        def.heartRateBpm,
        def.speedKph,
        if (kind == CompanionTileKind.speed) (recorder ?? core.rides.recorder).live,
      ]),
      builder: (context, _) => _frame(context, _label(context, def), _value(context, def)),
    );
  }

  String _recorded(BuildContext context, WorkoutRecorder rec) {
    final live = rec.live.value;
    if (live == null) return '--';
    final units = unitSystemOf(context);
    return switch (kind) {
      CompanionTileKind.rideTime => formatRideDuration(rec.elapsed.value),
      CompanionTileKind.distance =>
        live.distanceKm == null
            ? '-- ${units.distanceSymbol}'
            : '${units.fromKm(live.distanceKm!).toStringAsFixed(1)} ${units.distanceSymbol}',
      CompanionTileKind.avgPower => live.avgPowerW == null ? '-- W' : '${live.avgPowerW} W',
      _ => '--',
    };
  }

  String _label(BuildContext context, FitnessBikeDefinition? def) {
    final l = context.l;
    final erg = def?.trainerMode.value == TrainerMode.ergMode;
    return switch (kind) {
      // The mode rides along with the gear: "GEAR · SIM", or "ERG" while the
      // number is the target.
      // In % FTP the number is the percent; its watts ride along in the label.
      CompanionTileKind.gear =>
        erg
            ? (def?.ergTargetPercent != null ? '${l.ergMode} · ${def!.ergTargetPower.value} W' : l.ergMode)
            : '${l.rideGear} · ${l.simMode}',
      CompanionTileKind.ergTarget when def?.ergTargetPercent != null =>
        '${companionTileName(l, kind)} · ${def!.ergTargetPower.value} W',
      _ => companionTileName(l, kind),
    };
  }

  String _value(BuildContext context, FitnessBikeDefinition def) {
    final erg = def.trainerMode.value == TrainerMode.ergMode;
    final target = def.ergTargetPower.value;
    return switch (kind) {
      CompanionTileKind.gear =>
        erg
            ? (target == null ? '--' : formatErgTarget(target, percent: def.ergTargetPercent))
            : formatGearReadout(
                currentGear: def.currentGear.value,
                maxGear: def.maxGear,
                frontShiftEnabled: def.frontShiftEnabled,
                frontPosition: def.frontPosition,
              ),
      CompanionTileKind.power => def.powerW.value == null ? '-- W' : '${def.powerW.value} W',
      CompanionTileKind.cadence => def.cadenceRpm.value == null ? '-- rpm' : '${def.cadenceRpm.value} rpm',
      CompanionTileKind.ratio => erg ? '--' : formatGearRatio(def.gearRatio.value),
      CompanionTileKind.ergTarget => target == null ? '--' : formatErgTarget(target, percent: def.ergTargetPercent),
      CompanionTileKind.mode => erg ? 'ERG' : 'SIM',
      CompanionTileKind.heartRate => def.heartRateBpm.value == null ? '-- bpm' : '${def.heartRateBpm.value} bpm',
      CompanionTileKind.speed => _speed(context, def),
      _ => '',
    };
  }

  /// The recorded ride's speed (worked out from power when the trainer
  /// sends none), else the trainer's own.
  String _speed(BuildContext context, FitnessBikeDefinition def) {
    final units = unitSystemOf(context);
    final kph = (recorder ?? core.rides.recorder).live.value?.speedKph ?? def.speedKph.value;
    return kph == null ? '-- ${units.speedSymbol}' : '${units.fromKph(kph).toStringAsFixed(1)} ${units.speedSymbol}';
  }

  /// Power's or heart rate's zone right now: its index and how many there
  /// are. Null without an FTP or max heart rate, a reading, or (heart rate)
  /// under the lowest zone.
  ({int index, int count})? _zone(FitnessBikeDefinition def) {
    final prefs = core.rides.prefs;
    final (value, reference, edges, floor) = switch (kind) {
      CompanionTileKind.power => (
        def.powerW.value,
        prefs.ftpWatts,
        [for (final z in PowerZone.values) z.upToPercent],
        null,
      ),
      _ => (
        def.heartRateBpm.value,
        prefs.maxHeartRateBpm,
        [for (final z in HeartRateZone.values) z.upToPercent],
        heartRateZoneFloorPercent,
      ),
    };
    if (value == null || reference == null || reference <= 0) return null;
    final percent = (value * 100 / reference).round();
    if (floor != null && percent < floor) return null;
    final index = edges.indexWhere((edge) => edge == null || percent <= edge);
    return (index: index < 0 ? edges.length - 1 : index, count: edges.length);
  }

  /// "148 bpm" as the number and its unit, the unit drawn small.
  static (String, String?) _split(String value) {
    final space = value.lastIndexOf(' ');
    if (space > 0 && !value.substring(space + 1).contains(RegExp('[0-9]'))) {
      return (value.substring(0, space), value.substring(space + 1));
    }
    return (value, null);
  }

  Widget _frame(BuildContext context, String label, String value, {({int index, int count})? zone}) {
    final cs = Theme.of(context).colorScheme;
    final zoneColor = zone == null ? null : bkZoneColor(zone.index, zone.count);
    final (number, unit) = _split(value);
    final size = kind == CompanionTileKind.gear ? 64.0 : 56.0;
    final style = kind == CompanionTileKind.gear
        ? BkNumerals.gear(size, color: cs.foreground, height: 1.0)
        : BkNumerals.display(size, color: cs.foreground, height: 1.0);
    final centred = const {CompanionTileKind.gear, CompanionTileKind.ergTarget, CompanionTileKind.mode}.contains(kind);
    final labelStyle = context.typography.caption.copyWith(
      color: cs.mutedForeground,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.8,
    );
    final labelText = Text(label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: labelStyle);
    // Only the text gives way, so the icon and the zone chip need [room] for
    // themselves; without it they go, and the tint still tells the zone.
    const iconSize = 13.0, iconGap = 5.0, chipGap = 6.0;
    final chipWidth = zone == null ? 0.0 : _ZoneChip.widthOf(context, zone.index);
    List<Widget> labelRow({required bool expand, required double room}) => [
      if (room >= iconSize + iconGap) ...[
        Icon(companionTileIcon(kind), size: iconSize, color: cs.mutedForeground),
        const Gap(iconGap),
        Flexible(fit: expand ? FlexFit.tight : FlexFit.loose, child: labelText),
        if (zone != null && room >= iconSize + iconGap + chipGap + chipWidth) ...[
          const Gap(chipGap),
          _ZoneChip(index: zone.index, color: zoneColor!),
        ],
      ],
    ];
    Widget reading(AlignmentGeometry alignment) => FittedBox(
      fit: BoxFit.contain,
      alignment: alignment,
      child: Text.rich(
        TextSpan(
          text: number,
          children: [
            if (unit != null)
              TextSpan(
                // "%" sits on the number, a word unit a space away.
                text: unit == '%' ? unit : ' $unit',
                style: style.copyWith(fontSize: size * 0.4, color: cs.mutedForeground, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        key: ValueKey('companion-info-${kind.name}'),
        style: style,
      ),
    );
    final content = LayoutBuilder(
      builder: (context, constraints) {
        // Under the label a short tile (a low window, a one-row tile) would
        // leave the reading a sliver; there it goes beside the label instead,
        // as tall as the tile.
        final stackedRoom = constraints.maxHeight - 15 - 18;
        // The zone bar only where it doesn't cost the reading its place.
        final showBar = zone != null && stackedRoom - 10 >= _minStackedReading;
        if (stackedRoom < _minStackedReading) {
          // The label keeps its whole width while the reading still has
          // [_minInlineReadingWidth]; only a tile too narrow for both
          // shortens it.
          final labelRoom = math.max(0.0, constraints.maxWidth - 24 - 8 - _minInlineReadingWidth);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: labelRoom),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: labelRow(expand: false, room: labelRoom),
                  ),
                ),
                const Gap(8),
                Expanded(child: reading(AlignmentDirectional.centerEnd)),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: labelRow(expand: true, room: constraints.maxWidth - 24)),
              const Gap(2),
              Expanded(child: reading(centred ? Alignment.center : AlignmentDirectional.centerStart)),
              if (showBar) ...[const Gap(6), _ZoneBar(index: zone.index, count: zone.count)],
            ],
          ),
        );
      },
    );
    return Semantics(
      container: true,
      label: '$label $value',
      excludeSemantics: true,
      child: merged ? content : card(context, tint: zoneColor, child: content),
    );
  }
}

/// "Z4" on the zone's colour.
class _ZoneChip extends StatelessWidget {
  const _ZoneChip({required this.index, required this.color});

  final int index;
  final Color color;

  static const double _padding = 7;

  static String _text(int index) => 'Z${index + 1}';

  static TextStyle _style(BuildContext context) => context.typography.caption.copyWith(fontWeight: FontWeight.w700);

  /// How wide the chip for [index] draws.
  static double widthOf(BuildContext context, int index) {
    final painter = TextPainter(
      text: TextSpan(text: _text(index), style: DefaultTextStyle.of(context).style.merge(_style(context))),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width + 2 * _padding;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('companion-zone-chip'),
      padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 1),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99)),
      child: Text(
        _text(index),
        style: _style(context).copyWith(color: bkOnZoneColor(color)),
      ),
    );
  }
}

/// One segment per zone, those up to the current one in their colours.
class _ZoneBar extends StatelessWidget {
  const _ZoneBar({required this.index, required this.count});

  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      key: const ValueKey('companion-zone-bar'),
      height: 4,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) const Gap(2),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: i <= index ? bkZoneColor(i, count) : cs.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The gear overlay's card, live, scaled to its tile. The −/+ stay off: the
/// page has its own buttons.
class _RideCard extends StatefulWidget {
  const _RideCard({required this.definition});

  final FitnessBikeDefinition definition;

  @override
  State<_RideCard> createState() => _RideCardState();
}

class _RideCardState extends State<_RideCard> {
  late final ValueNotifier<TrainerOverlayState> _state = ValueNotifier(_read());
  late Listenable _live;

  FitnessBikeDefinition get _def => widget.definition;

  Listenable _listenTo(FitnessBikeDefinition d) => Listenable.merge([
    d.currentGear,
    d.gearRatio,
    d.trainerMode,
    d.ergTargetPower,
    d.powerW,
    d.cadenceRpm,
    d.frontRing,
  ]);

  @override
  void initState() {
    super.initState();
    _live = _listenTo(_def)..addListener(_refresh);
  }

  @override
  void didUpdateWidget(_RideCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.definition != widget.definition) {
      _live.removeListener(_refresh);
      _live = _listenTo(_def)..addListener(_refresh);
      _refresh();
    }
  }

  @override
  void dispose() {
    _live.removeListener(_refresh);
    _state.dispose();
    super.dispose();
  }

  TrainerOverlayState _read() {
    final fields = {...core.settings.getOverlayFields()}..remove(OverlayField.controls);
    return TrainerOverlayState(
      gear: _def.currentGear.value,
      maxGear: _def.maxGear,
      gearRatio: _def.gearRatio.value,
      mode: _def.trainerMode.value,
      powerW: _def.powerW.value,
      cadenceRpm: _def.cadenceRpm.value,
      ergTargetW: _def.ergTargetPower.value,
      ergTargetPct: _def.ergTargetPercent,
      fields: fields,
      frontShiftEnabled: _def.frontShiftEnabled,
      frontPosition: _def.frontPosition,
      wattsPerKg: wattsPerKgFor(powerW: _def.powerW.value, riderWeightKg: _def.riderWeightKg.value, fields: fields),
    );
  }

  void _refresh() => _state.value = _read();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        fit: BoxFit.contain,
        child: ValueListenableBuilder<TrainerOverlayState>(
          valueListenable: _state,
          builder: (context, s, child) =>
              SizedBox(width: TrainerOverlayView.fitWindowSizeOf(context, s, drag: false).width, child: child),
          child: TrainerOverlayView(state: _state, pill: true),
        ),
      ),
    );
  }
}

extension on BuildContext {
  AppLocalizations get l => AppLocalizations.of(this);
}
