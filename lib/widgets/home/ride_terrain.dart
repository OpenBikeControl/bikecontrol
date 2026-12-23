import 'dart:async';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/terrain/manual_terrain.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/home/ride_overlay_notice.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// A slope in 0.01 % as "3.0 %", without its sign: the words say up or down.
String formatTerrainGrade(BuildContext context, int grade001Pct) {
  final number = NumberFormat('0.0', Localizations.localeOf(context).toString());
  return '${number.format(grade001Pct.abs() / 100)} %';
}

String _formatWind(int kph) => '${kph.abs()} km/h';

/// "3.0 % climb · 10 km/h headwind": the rider's terrain in one line.
String rideTerrainSummary(BuildContext context, {required int grade001Pct, required int windKph}) {
  final l = context.i18n;
  final grade = formatTerrainGrade(context, grade001Pct);
  final slope = grade001Pct == 0
      ? l.rideTerrainFlatRoad
      : grade001Pct > 0
      ? l.rideTerrainClimb(grade)
      : l.rideTerrainDescent(grade);
  final wind = windKph == 0
      ? l.rideTerrainStillAir
      : windKph > 0
      ? l.rideTerrainHeadwind(_formatWind(windKph))
      : l.rideTerrainTailwind(_formatWind(windKph));
  return '$slope · $wind';
}

/// The terrain line at the foot of Ride's shifting card, in SIM and Zone
/// mode: the rider's slope and wind, opening the terrain sheet. Only with
/// BikeControl itself picked as the trainer app and no app connected (see
/// [ManualTerrain.inCharge]); otherwise the card stays as it always was.
/// Nothing in ERG, where the trainer holds power.
class RideTerrainLine extends StatefulWidget {
  const RideTerrainLine({super.key, required this.definition, required this.terrain, this.live = true});

  final FitnessBikeDefinition definition;
  final ManualTerrain terrain;

  /// Re-checks every two seconds whether the terrain is still BikeControl's. Off under the
  /// screenshot harness, where a periodic timer never lets a frame settle.
  final bool live;

  @override
  State<RideTerrainLine> createState() => _RideTerrainLineState();
}

class _RideTerrainLineState extends State<RideTerrainLine> {
  Timer? _ticker;
  late bool _inCharge = widget.terrain.inCharge;

  @override
  void initState() {
    super.initState();
    if (widget.live) {
      _ticker = Timer.periodic(const Duration(seconds: 2), (_) {
        final inCharge = widget.terrain.inCharge;
        if (inCharge != _inCharge) setState(() => _inCharge = inCharge);
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final definition = widget.definition;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.terrain, definition.trainerMode]),
      builder: (context, _) {
        if (definition.trainerMode.value == TrainerMode.ergMode) return const SizedBox.shrink();
        final l = context.i18n;
        // Another trainer app picked, or one connected: the terrain is the
        // app's, and the card stays as it always was.
        if (!_inCharge) return const SizedBox.shrink();
        return RideSettingsLine(
          key: const ValueKey('ride-terrain-line'),
          icon: LucideIcons.mountain,
          text: rideTerrainSummary(
            context,
            grade001Pct: widget.terrain.grade001Pct,
            windKph: widget.terrain.windKph,
          ),
          linkLabel: l.rideTerrainTitle,
          onPressed: () => showRideTerrainSheet(context, widget.terrain),
        );
      },
    );
  }
}

/// Opens the terrain sheet: presets for one tap, sliders for exact values.
/// Every change goes to the trainer at once.
Future<void> showRideTerrainSheet(BuildContext context, ManualTerrain terrain) async {
  await openSheet<void>(
    context: context,
    position: OverlayPosition.bottom,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: RideTerrainForm(terrain: terrain, onDone: () => closeSheet(sheetContext)),
            ),
          ),
        ),
      ),
    ),
  );
}

class RideTerrainForm extends StatelessWidget {
  const RideTerrainForm({super.key, required this.terrain, this.onDone});

  final ManualTerrain terrain;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final l = context.i18n;
    final cs = Theme.of(context).colorScheme;
    final muted = context.typography.xSmall.copyWith(color: cs.mutedForeground);
    return ListenableBuilder(
      listenable: terrain,
      builder: (context, _) {
        final grade = terrain.grade001Pct;
        final wind = terrain.windKph;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.rideTerrainTitle, style: context.typography.xLarge.copyWith(fontWeight: FontWeight.w700)),
            const Gap(4),
            Text(l.rideTerrainNote, style: context.typography.small.copyWith(color: cs.mutedForeground)),
            const Gap(16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in ManualTerrain.presetGrades001Pct)
                  _PresetChip(
                    key: ValueKey('ride-terrain-preset-$preset'),
                    label: _presetLabel(context, l, preset),
                    selected: preset == grade,
                    onPressed: () => terrain.setGrade001Pct(preset),
                  ),
              ],
            ),
            const Gap(20),
            _SliderHeader(
              label: l.rideTerrainSlope,
              value: grade == 0
                  ? l.rideTerrainFlatRoad
                  : '${grade < 0 ? '−' : '+'}${formatTerrainGrade(context, grade)}',
            ),
            Slider(
              key: const ValueKey('ride-terrain-slope'),
              value: SliderValue.single(grade.toDouble()),
              min: ManualTerrain.minGrade001Pct.toDouble(),
              max: ManualTerrain.maxGrade001Pct.toDouble(),
              divisions:
                  (ManualTerrain.maxGrade001Pct - ManualTerrain.minGrade001Pct) ~/ ManualTerrain.gradeStep001Pct,
              onChanged: (v) => terrain.setGrade001Pct(v.value.round()),
            ),
            const Gap(6),
            _SliderEnds(
              start: '${l.rideTerrainDescentEnd} −${formatTerrainGrade(context, ManualTerrain.minGrade001Pct)}',
              end: '${l.rideTerrainClimbEnd} +${formatTerrainGrade(context, ManualTerrain.maxGrade001Pct)}',
              style: muted,
            ),
            const Gap(20),
            _SliderHeader(
              label: l.rideTerrainWind,
              value: wind == 0
                  ? l.rideTerrainStillAir
                  : wind > 0
                  ? l.rideTerrainHeadwind(_formatWind(wind))
                  : l.rideTerrainTailwind(_formatWind(wind)),
            ),
            Slider(
              key: const ValueKey('ride-terrain-wind'),
              value: SliderValue.single(wind.toDouble()),
              min: ManualTerrain.minWindKph.toDouble(),
              max: ManualTerrain.maxWindKph.toDouble(),
              divisions: ManualTerrain.maxWindKph - ManualTerrain.minWindKph,
              onChanged: (v) => terrain.setWindKph(v.value.round()),
            ),
            const Gap(6),
            _SliderEnds(
              start: '${l.rideTerrainTailwindEnd} ${_formatWind(ManualTerrain.minWindKph)}',
              end: '${l.rideTerrainHeadwindEnd} ${_formatWind(ManualTerrain.maxWindKph)}',
              style: muted,
            ),
            if (onDone != null) ...[
              const Gap(20),
              Button.primary(onPressed: onDone, alignment: Alignment.center, child: Text(l.done)),
            ],
          ],
        );
      },
    );
  }

  static String _presetLabel(BuildContext context, AppLocalizations l, int grade001Pct) {
    final name = switch (grade001Pct) {
      0 => l.rideTerrainPresetFlat,
      150 => l.rideTerrainPresetRolling,
      300 => l.rideTerrainPresetClimb,
      _ => l.rideTerrainPresetSteep,
    };
    return grade001Pct == 0 ? name : '$name ${formatTerrainGrade(context, grade001Pct)}';
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({super.key, required this.label, required this.selected, required this.onPressed});

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Button(
      style: selected
          ? const ButtonStyle.primary(size: ButtonSize.small)
          : const ButtonStyle.secondary(size: ButtonSize.small),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class _SliderHeader extends StatelessWidget {
  const _SliderHeader({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = context.typography.small.copyWith(fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style.copyWith(color: cs.primary)),
        ],
      ),
    );
  }
}

class _SliderEnds extends StatelessWidget {
  const _SliderEnds({required this.start, required this.end, required this.style});

  final String start;
  final String end;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(start, style: style)),
        Text(end, style: style),
      ],
    );
  }
}

