import 'dart:math' as math;

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/services/rides/ride_format.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/workout/workout_summary.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Power and heart rate as stacked strips on one time axis — no dual axis —
/// with pauses hatched across all of them and the lines broken there. Power
/// in the brand accent, heart rate in secondary ink (red means error here).
///
/// [compact] is the summary card's strip pair; the full chart on Details adds
/// cadence, (with virtual shifting) the gear as a step line and (with a
/// course from the trainer app) the elevation profile, value ticks,
/// the dashed average, the time axis and a scrub (hover, or press and drag)
/// that reads out every series at a moment.
class RideChartView extends StatefulWidget {
  const RideChartView({super.key, required this.summary, this.compact = false});

  final WorkoutSummary summary;
  final bool compact;

  @override
  State<RideChartView> createState() => _RideChartViewState();
}

class _RideChartViewState extends State<RideChartView> {
  /// The scrubbed bucket, or null.
  int? _scrub;

  RideChart? get _chart => widget.summary.chart;

  void _scrubAt(Offset local, Size size, _Geometry g) {
    final chart = _chart;
    if (chart == null) return;
    final count = _Geometry.countOf(chart);
    if (count == 0) return;
    final t = ((local.dx - g.left) / g.width).clamp(0.0, 1.0);
    final i = (t * (count - 1)).round();
    if (i != _scrub) setState(() => _scrub = i);
  }

  @override
  Widget build(BuildContext context) {
    final chart = _chart;
    if (chart == null || !_Geometry.hasStrips(chart, compact: widget.compact)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    // A painter has no DefaultTextStyle: give its text the app's family.
    final base = DefaultTextStyle.of(context).style;
    final typography = context.typography;
    TextStyle ui(TextStyle s) => base.merge(s);
    final style = _ChartStyle(
      accent: cs.primary,
      heart: cs.mutedForeground,
      cadence: cs.foreground.withValues(alpha: 0.7),
      grid: cs.border,
      ink: cs.foreground,
      compare: bkCompareColor(context),
      muted: cs.mutedForeground,
      card: cs.card,
      label: ui(typography.xSmall.copyWith(fontWeight: FontWeight.w600, color: cs.foreground)),
      unit: ui(typography.xSmall.copyWith(fontWeight: FontWeight.w500, color: cs.mutedForeground)),
      tick: ui(typography.xSmall.copyWith(color: cs.mutedForeground, fontFeatures: BkNumerals.tabular)),
    );
    final hrAvg = widget.summary.avgHeartRateBpm;
    final labels = _Labels(
      power: l10n.sensorQuantityPower,
      heart: l10n.sensorQuantityHeartRate,
      cadence: l10n.sensorQuantityCadence,
      gear: l10n.ridesGear,
      elevation: l10n.ridesElevation,
      ascent: switch (chart.ascentM) {
        final a? => '↑ ${a.round()} m',
        null => null,
      },
      heartUnit: widget.compact && hrAvg > 0 ? 'Ø $hrAvg bpm' : 'bpm',
      pause: l10n.ridesPause,
      minutes: 'min',
      avg: widget.summary.avgPowerW > 0 ? 'Ø ${widget.summary.avgPowerW}' : null,
    );
    return Semantics(
      label: l10n.ridesChartA11y,
      image: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final g = _Geometry.of(chart, width: width, compact: widget.compact, tick: style.tick);
          final painter = _RideChartPainter(
            chart: chart,
            geometry: g,
            style: style,
            labels: labels,
            avgPower: widget.summary.avgPowerW,
            compact: widget.compact,
            scrub: _scrub,
          );
          final canvas = CustomPaint(size: Size(width, g.height), painter: painter);
          if (widget.compact) return canvas;
          return MouseRegion(
            onHover: (e) => _scrubAt(e.localPosition, Size(width, g.height), g),
            onExit: (_) => setState(() => _scrub = null),
            child: Listener(
              onPointerDown: (e) => _scrubAt(e.localPosition, Size(width, g.height), g),
              onPointerMove: (e) => _scrubAt(e.localPosition, Size(width, g.height), g),
              onPointerUp: (_) => setState(() => _scrub = null),
              onPointerCancel: (_) => setState(() => _scrub = null),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  canvas,
                  if (_scrub case final i?) _tooltip(context, chart, g, i, l10n),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _tooltip(BuildContext context, RideChart chart, _Geometry g, int i, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    int? at(List<int?> values) => i < values.length ? values[i] : null;
    final p = at(chart.power);
    final p2 = at(chart.comparePower);
    final h = at(chart.heartRate);
    final h2 = at(chart.compareHeartRate);
    final c = at(chart.cadence);
    final c2 = at(chart.compareCadence);
    final gear = at(chart.gear);
    final elevation = i < chart.elevation.length ? chart.elevation[i] : null;
    final grade = i < chart.grade.length ? chart.grade[i] : null;
    final x = g.xAt(i);
    final bold = context.typography.xSmall.copyWith(
      fontWeight: FontWeight.w600,
      color: cs.foreground,
      fontFeatures: BkNumerals.tabular,
    );
    final muted = context.typography.xSmall.copyWith(color: cs.mutedForeground);
    Widget key(Color c) => Container(width: 8, height: 2, margin: const EdgeInsets.only(right: 5), color: c);
    final paused = p == null && h == null && c == null && p2 == null && h2 == null && c2 == null;
    return Positioned(
      left: math.min(math.max(0, x + 10), g.left + g.width - 96),
      top: 0,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: cs.muted,
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [BoxShadow(blurRadius: 18, offset: Offset(0, 8), color: Color(0x33000000))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(formatRideDuration(Duration(seconds: i * chart.stepSeconds)), style: bold),
              if (paused) Text(l10n.ridesPause, style: muted),
              if (p != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(cs.primary),
                    Text('$p', style: bold),
                    Text(' W', style: muted),
                  ],
                ),
              if (p2 != null)
                Row(
                  key: const ValueKey('ride-chart-tooltip-compare-power'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(bkCompareColor(context)),
                    Text('$p2', style: bold),
                    Text(' W', style: muted),
                  ],
                ),
              if (h != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(cs.mutedForeground),
                    Text('$h', style: bold),
                    Text(' bpm', style: muted),
                  ],
                ),
              if (h2 != null && h2 > 0)
                Row(
                  key: const ValueKey('ride-chart-tooltip-compare-heartRate'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(bkCompareColor(context)),
                    Text('$h2', style: bold),
                    Text(' bpm', style: muted),
                  ],
                ),
              if (c != null && g.cadenceTop != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(cs.foreground.withValues(alpha: 0.7)),
                    Text('$c', style: bold),
                    Text(' rpm', style: muted),
                  ],
                ),
              if (c2 != null && g.cadenceTop != null)
                Row(
                  key: const ValueKey('ride-chart-tooltip-compare-cadence'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(bkCompareColor(context)),
                    Text('$c2', style: bold),
                    Text(' rpm', style: muted),
                  ],
                ),
              if (elevation != null && g.elevationTop != null)
                Row(
                  key: const ValueKey('ride-chart-tooltip-elevation'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(cs.mutedForeground),
                    Text('${elevation.round()}', style: bold),
                    Text(' m', style: muted),
                    if (grade != null && !paused) ...[
                      Text(' · ', style: muted),
                      Text(grade.toStringAsFixed(1), style: bold),
                      Text(' %', style: muted),
                    ],
                  ],
                ),
              if (gear != null && !paused && g.gearTop != null)
                Row(
                  key: const ValueKey('ride-chart-tooltip-gear'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    key(cs.primary),
                    Text(l10n.gearNumber(gear), style: bold),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartStyle {
  const _ChartStyle({
    required this.accent,
    required this.heart,
    required this.cadence,
    required this.grid,
    required this.ink,
    required this.compare,
    required this.muted,
    required this.card,
    required this.label,
    required this.unit,
    required this.tick,
  });

  final Color accent, heart, cadence, grid, ink, compare, muted, card;
  final TextStyle label, unit, tick;
}

class _Labels {
  const _Labels({
    required this.power,
    required this.heart,
    required this.cadence,
    required this.gear,
    required this.elevation,
    required this.ascent,
    required this.heartUnit,
    required this.pause,
    required this.minutes,
    required this.avg,
  });

  final String power, heart, cadence, gear, elevation, heartUnit, pause, minutes;
  final String? avg, ascent;
}

/// Where everything goes, in logical px.
class _Geometry {
  _Geometry({
    required this.left,
    required this.width,
    required this.count,
    required this.powerTop,
    required this.powerHeight,
    required this.heartTop,
    required this.heartHeight,
    required this.cadenceTop,
    required this.cadenceHeight,
    required this.gearTop,
    required this.gearHeight,
    required this.elevationTop,
    required this.elevationHeight,
    required this.elevationMin,
    required this.elevationMax,
    required this.plotBottom,
    required this.height,
    required this.powerMax,
    required this.heartMin,
    required this.heartMax,
    required this.cadenceMax,
    required this.gearMin,
    required this.gearMax,
    required this.axisY,
    this.pauseLabelY,
  });

  final double left, width;
  final int count;
  final double? powerTop, powerHeight, heartTop, heartHeight;

  /// Cadence and gear: the full chart only.
  final double? cadenceTop, cadenceHeight, gearTop, gearHeight;

  /// The elevation profile: the full chart only, with a course.
  final double? elevationTop, elevationHeight;
  final double elevationMin, elevationMax;

  /// Where the last strip ends.
  final double plotBottom;
  final double height;
  final double powerMax, heartMin, heartMax;
  final double cadenceMin = 0, cadenceMax;
  final int gearMin, gearMax;
  final double? axisY;

  /// Where the pauses' labels stand: a row of their own above the first
  /// strip, clear of its title ("Power · W"). Null without labelled pauses.
  final double? pauseLabelY;

  double xAt(int i) => left + (count <= 1 ? 0 : i / (count - 1) * width);

  double xAtSeconds(int s, int step) => left + (count <= 1 ? 0 : (s / step) / (count - 1) * width).clamp(0, width);

  static int countOf(RideChart chart) => [
    chart.power.length,
    chart.heartRate.length,
    chart.cadence.length,
    chart.gear.length,
    chart.elevation.length,
  ].reduce(math.max);

  /// Whether there is anything to draw: the compact strip pair shows power
  /// and heart rate only.
  static bool hasStrips(RideChart chart, {required bool compact}) =>
      chart.hasPower || chart.hasHeartRate || (!compact && (chart.hasCadence || chart.hasGear || chart.hasElevation));

  static _Geometry of(RideChart chart, {required double width, required bool compact, required TextStyle tick}) {
    final count = countOf(chart);
    final hasP = chart.hasPower, hasH = chart.hasHeartRate;
    final hasC = !compact && chart.hasCadence, hasG = !compact && chart.hasGear;
    final hasE = !compact && chart.hasElevation;
    // At least 20 m tall, so a flat course stays flat instead of every
    // metre filling the strip; ticks on whole 10 m.
    final alts = chart.elevation.whereType<double>();
    final altLo = alts.isEmpty ? 0.0 : alts.reduce(math.min);
    final altHi = alts.isEmpty ? 0.0 : alts.reduce(math.max);
    final altPad = math.max(0.0, 20 - (altHi - altLo)) / 2;
    final elevationMin = ((altLo - altPad) / 10).floor() * 10.0;
    final elevationMax = math.max(elevationMin + 20, ((altHi + altPad) / 10).ceil() * 10.0);
    // The second meter shares the power strip's scale.
    final peak = [...chart.power, if (!compact) ...chart.comparePower].whereType<int>().fold<int>(0, math.max);
    final powerMax = compact ? math.max(peak * 1.05, 100.0) : (math.max(peak, 100) / 100).ceil() * 100.0;
    final hrs = [...chart.heartRate, if (!compact) ...chart.compareHeartRate].whereType<int>().where((v) => v > 0);
    final hrLo = hrs.isEmpty ? 60 : hrs.reduce(math.min);
    final hrHi = hrs.isEmpty ? 180 : hrs.reduce(math.max);
    final heartMin = compact ? hrLo - 5.0 : ((hrLo - 5) / 20).floor() * 20.0;
    final heartMax = compact ? hrHi + 5.0 : math.max(heartMin + 40, ((hrHi + 5) / 20).ceil() * 20.0);
    // Cadence from 0, so coasting reads as the drop it is.
    final cadencePeak = [...chart.cadence, ...chart.compareCadence].whereType<int>().fold<int>(0, math.max);
    final cadenceMax = (math.max(cadencePeak, 60) / 30).ceil() * 30.0;
    final gears = chart.gear.whereType<int>();
    final gearLo = gears.isEmpty ? 1 : gears.reduce(math.min);
    final gearHi = gears.isEmpty ? 1 : gears.reduce(math.max);
    // A ride in one gear still gets a strip with room above and below.
    final gearMin = gearHi > gearLo ? gearLo : gearLo - 1;
    final gearMax = gearHi > gearLo ? gearHi : gearHi + 1;
    final labelH = (tick.fontSize ?? 11) + 8;
    final left = compact ? 0.0 : 30.0;
    final plotW = width - left - (compact ? 0 : 4);
    double y = compact ? labelH + 2 : labelH + 6;
    // The pauses' labels get their own row above the first strip's title.
    double? pauseLabelY;
    if (!compact && chart.pauses.isNotEmpty) {
      pauseLabelY = labelH - 2;
      y += labelH;
    }
    double? pTop, pH, hTop, hH, cTop, cH, gTop, gH, eTop, eH;
    if (hasP) {
      pTop = y;
      pH = compact ? 40 : 96;
      y += pH + (compact ? 6 : 10);
    }
    if (hasH) {
      y += labelH;
      hTop = y;
      hH = compact ? 22 : 58;
      y += hH;
    }
    if (hasC) {
      if (hasP || hasH) y += 14;
      y += labelH;
      cTop = y;
      cH = 48;
      y += cH;
    }
    if (hasG) {
      if (hasP || hasH || hasC) y += 14;
      y += labelH;
      gTop = y;
      gH = 48;
      // Room under the lowest gear, so it never reads as the time axis.
      y += gH + 6;
    }
    if (hasE) {
      if (hasP || hasH || hasC || hasG) y += 14;
      y += labelH;
      eTop = y;
      eH = 56;
      y += eH;
    }
    final plotBottom = y;
    double? axis;
    if (!compact) {
      axis = y;
      y += labelH + 4;
    } else {
      y += 4;
    }
    return _Geometry(
      left: left,
      width: plotW,
      count: count,
      powerTop: pTop,
      powerHeight: pH,
      heartTop: hTop,
      heartHeight: hH,
      cadenceTop: cTop,
      cadenceHeight: cH,
      gearTop: gTop,
      gearHeight: gH,
      elevationTop: eTop,
      elevationHeight: eH,
      elevationMin: elevationMin,
      elevationMax: elevationMax,
      plotBottom: plotBottom,
      height: y,
      powerMax: powerMax,
      heartMin: heartMin,
      heartMax: heartMax,
      cadenceMax: cadenceMax,
      gearMin: gearMin,
      gearMax: gearMax,
      axisY: axis,
      pauseLabelY: pauseLabelY,
    );
  }
}

class _RideChartPainter extends CustomPainter {
  _RideChartPainter({
    required this.chart,
    required this.geometry,
    required this.style,
    required this.labels,
    required this.avgPower,
    required this.compact,
    required this.scrub,
  });

  final RideChart chart;
  final _Geometry geometry;
  final _ChartStyle style;
  final _Labels labels;
  final int avgPower;
  final bool compact;
  final int? scrub;

  void _text(Canvas canvas, String s, TextStyle ts, Offset at, {TextAlign align = TextAlign.left, TextSpan? tail}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: ts, children: [?tail]),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = switch (align) {
      TextAlign.right || TextAlign.end => at.dx - tp.width,
      TextAlign.center => at.dx - tp.width / 2,
      _ => at.dx,
    };
    tp.paint(canvas, Offset(dx, at.dy - tp.height));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    final grid = Paint()
      ..color = style.grid
      ..strokeWidth = 1;
    final top = g.powerTop ?? g.heartTop ?? g.cadenceTop ?? g.gearTop ?? g.elevationTop ?? 0;
    final bottom = g.plotBottom;

    // Pauses: a hatched column across both strips.
    // The right edge of the last pause label drawn: two pauses close together
    // name only the first, rather than printing one label over the other.
    double labelsEnd = double.negativeInfinity;
    for (final (start, end) in chart.pauses) {
      final x0 = g.xAtSeconds(start, chart.stepSeconds);
      final x1 = g.xAtSeconds(end, chart.stepSeconds);
      if (x1 - x0 < 1) continue;
      final rect = Rect.fromLTRB(x0, top, x1, bottom);
      canvas.save();
      canvas.clipRect(rect);
      final hatch = Paint()
        ..color = style.muted.withValues(alpha: 0.35)
        ..strokeWidth = 1;
      for (double d = rect.left - rect.height; d < rect.right; d += 6) {
        canvas.drawLine(Offset(d, rect.bottom), Offset(d + rect.height, rect.top), hatch);
      }
      canvas.restore();
      if (!compact && g.pauseLabelY != null) {
        final labelStyle = style.tick.copyWith(fontWeight: FontWeight.w600);
        final w = (TextPainter(
          text: TextSpan(text: labels.pause, style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout()).width;
        // Centred on the pause, kept inside the plot.
        final x = ((x0 + x1) / 2 - w / 2).clamp(g.left, math.max(g.left, g.left + g.width - w)).toDouble();
        if (x >= labelsEnd + 6) {
          _text(canvas, labels.pause, labelStyle, Offset(x, g.pauseLabelY!));
          labelsEnd = x + w;
        }
      }
    }

    if (g.powerTop case final pTop?) {
      final pH = g.powerHeight!;
      double y(num v) => pTop + pH - (v / g.powerMax).clamp(0, 1) * pH;
      if (compact) {
        canvas.drawLine(Offset(g.left, pTop + pH), Offset(g.left + g.width, pTop + pH), grid);
      } else {
        for (final v in [0, g.powerMax / 2, g.powerMax]) {
          canvas.drawLine(Offset(g.left, y(v)), Offset(g.left + g.width, y(v)), grid);
          _text(canvas, '${v.round()}', style.tick, Offset(g.left - 6, y(v) + 5), align: TextAlign.right);
        }
      }
      _series(canvas, chart.power, y, baseline: pTop + pH, color: style.accent, fill: true);
      // A second power meter: a thin orange line over the main power.
      if (!compact && chart.hasComparePower) {
        _series(
          canvas,
          chart.comparePower,
          y,
          baseline: pTop + pH,
          color: style.compare,
          fill: false,
          width: 1.1,
        );
      }
      if (!compact && avgPower > 0) {
        final ay = y(avgPower);
        final dash = Paint()
          ..color = style.ink.withValues(alpha: 0.45)
          ..strokeWidth = 1;
        for (double x = g.left; x < g.left + g.width; x += 6) {
          canvas.drawLine(Offset(x, ay), Offset(math.min(x + 3, g.left + g.width), ay), dash);
        }
        if (labels.avg case final avg?) {
          _text(canvas, avg, style.tick, Offset(g.left + g.width, ay - 3), align: TextAlign.right);
        }
      }
      _text(
        canvas,
        labels.power,
        style.label,
        Offset(g.left, pTop - (compact ? 5 : 6)),
        tail: TextSpan(text: ' · W', style: style.unit),
      );
    }

    if (g.heartTop case final hTop?) {
      final hH = g.heartHeight!;
      double y(num v) => hTop + hH - ((v - g.heartMin) / (g.heartMax - g.heartMin)).clamp(0, 1) * hH;
      if (compact) {
        canvas.drawLine(Offset(g.left, hTop + hH), Offset(g.left + g.width, hTop + hH), grid);
      } else {
        final step = (g.heartMax - g.heartMin) / 2;
        for (final v in [g.heartMin, g.heartMin + step, g.heartMax]) {
          canvas.drawLine(Offset(g.left, y(v)), Offset(g.left + g.width, y(v)), grid);
          _text(canvas, '${v.round()}', style.tick, Offset(g.left - 6, y(v) + 5), align: TextAlign.right);
        }
      }
      _series(canvas, chart.heartRate, y, baseline: hTop + hH, color: style.heart, fill: false);
      if (!compact && chart.hasCompare(SensorQuantity.heartRate)) {
        _series(
          canvas,
          chart.compareHeartRate,
          y,
          baseline: hTop + hH,
          color: style.compare,
          fill: false,
          width: 1.1,
        );
      }
      _text(
        canvas,
        labels.heart,
        style.label,
        Offset(g.left, hTop - (compact ? 5 : 8)),
        tail: TextSpan(text: ' · ${labels.heartUnit}', style: style.unit),
      );
    }

    if (g.cadenceTop case final cTop?) {
      final cH = g.cadenceHeight!;
      double y(num v) => _cadenceY(v, cTop, cH);
      for (final v in [0, g.cadenceMax / 2, g.cadenceMax]) {
        canvas.drawLine(Offset(g.left, y(v)), Offset(g.left + g.width, y(v)), grid);
        _text(canvas, '${v.round()}', style.tick, Offset(g.left - 6, y(v) + 5), align: TextAlign.right);
      }
      _series(canvas, chart.cadence, y, baseline: cTop + cH, color: style.cadence, fill: false);
      if (chart.hasCompare(SensorQuantity.cadence)) {
        _series(
          canvas,
          chart.compareCadence,
          y,
          baseline: cTop + cH,
          color: style.compare,
          fill: false,
          width: 1.1,
        );
      }
      _text(
        canvas,
        labels.cadence,
        style.label,
        Offset(g.left, cTop - 8),
        tail: TextSpan(text: ' · rpm', style: style.unit),
      );
    }

    if (g.gearTop case final gTop?) {
      final gH = g.gearHeight!;
      double y(num v) => _gearY(v, gTop, gH);
      for (final v in {g.gearMin, g.gearMax}) {
        canvas.drawLine(Offset(g.left, y(v)), Offset(g.left + g.width, y(v)), grid);
        _text(canvas, '$v', style.tick, Offset(g.left - 6, y(v) + 5), align: TextAlign.right);
      }
      _steps(canvas, chart.gear, y, color: style.accent);
      _text(canvas, labels.gear, style.label, Offset(g.left, gTop - 8));
    }

    if (g.elevationTop case final eTop?) {
      final eH = g.elevationHeight!;
      double y(num v) => _elevationY(v, eTop, eH);
      for (final v in {g.elevationMin, g.elevationMax}) {
        canvas.drawLine(Offset(g.left, y(v)), Offset(g.left + g.width, y(v)), grid);
        _text(canvas, '${v.round()}', style.tick, Offset(g.left - 6, y(v) + 5), align: TextAlign.right);
      }
      _profile(canvas, chart.elevation, y, baseline: eTop + eH, color: style.muted);
      _text(
        canvas,
        labels.elevation,
        style.label,
        Offset(g.left, eTop - 8),
        tail: TextSpan(text: ' · m', style: style.unit),
      );
      if (labels.ascent case final ascent?) {
        _text(canvas, ascent, style.tick, Offset(g.left + g.width, eTop - 8), align: TextAlign.right);
      }
    }

    if (g.axisY case final axis?) {
      canvas.drawLine(
        Offset(g.left, axis),
        Offset(g.left + g.width, axis),
        Paint()
          ..color = style.ink.withValues(alpha: 0.5)
          ..strokeWidth = 1,
      );
      final totalMin = chart.totalSeconds / 60;
      final every = totalMin <= 20
          ? 5
          : totalMin <= 60
          ? 10
          : totalMin <= 150
          ? 30
          : 60;
      for (var m = 0; m <= totalMin; m += every) {
        final x = g.xAtSeconds(m * 60, chart.stepSeconds);
        final last = m + every > totalMin;
        _text(
          canvas,
          last && m > 0 ? '$m ${labels.minutes}' : '$m',
          style.tick,
          Offset(x, axis + 15),
          align: m == 0 ? TextAlign.left : (last ? TextAlign.right : TextAlign.center),
        );
      }
    }

    if (scrub case final i?) {
      final x = g.xAt(i);
      canvas.drawLine(
        Offset(x, top),
        Offset(x, g.axisY ?? bottom),
        Paint()
          ..color = style.ink.withValues(alpha: 0.5)
          ..strokeWidth = 1,
      );
      void dot(double? v, double Function(num) y, Color c) {
        if (v == null) return;
        canvas.drawCircle(Offset(x, y(v)), 5, Paint()..color = style.card);
        canvas.drawCircle(Offset(x, y(v)), 4, Paint()..color = c);
      }

      if (g.powerTop case final pTop?) {
        final p = i < chart.power.length ? chart.power[i] : null;
        dot(p?.toDouble(), (v) => pTop + g.powerHeight! - (v / g.powerMax).clamp(0, 1) * g.powerHeight!, style.accent);
      }
      if (g.heartTop case final hTop?) {
        final h = i < chart.heartRate.length ? chart.heartRate[i] : null;
        dot(
          h?.toDouble(),
          (v) => hTop + g.heartHeight! - ((v - g.heartMin) / (g.heartMax - g.heartMin)).clamp(0, 1) * g.heartHeight!,
          style.heart,
        );
      }
      if (g.cadenceTop case final cTop?) {
        final c = i < chart.cadence.length ? chart.cadence[i] : null;
        dot(c?.toDouble(), (v) => _cadenceY(v, cTop, g.cadenceHeight!), style.cadence);
      }
      if (g.gearTop case final gTop?) {
        final gear = i < chart.gear.length ? chart.gear[i] : null;
        dot(gear?.toDouble(), (v) => _gearY(v, gTop, g.gearHeight!), style.accent);
      }
      if (g.elevationTop case final eTop?) {
        final e = i < chart.elevation.length ? chart.elevation[i] : null;
        dot(e, (v) => _elevationY(v, eTop, g.elevationHeight!), style.muted);
      }
    }
  }

  double _cadenceY(num v, double top, double height) =>
      top + height - ((v - geometry.cadenceMin) / (geometry.cadenceMax - geometry.cadenceMin)).clamp(0, 1) * height;

  double _gearY(num v, double top, double height) =>
      top + height - ((v - geometry.gearMin) / (geometry.gearMax - geometry.gearMin)).clamp(0, 1) * height;

  double _elevationY(num v, double top, double height) =>
      top +
      height -
      ((v - geometry.elevationMin) / (geometry.elevationMax - geometry.elevationMin)).clamp(0, 1) * height;

  /// The elevation as a filled profile: unlike the other series it carries
  /// on through a pause, where the rider stood still on the course.
  void _profile(
    Canvas canvas,
    List<double?> values,
    double Function(num) y, {
    required double baseline,
    required Color color,
  }) {
    final g = geometry;
    final points = [
      for (var i = 0; i < values.length; i++)
        if (values[i] case final v?) Offset(g.xAt(i), y(v)),
    ];
    if (points.isEmpty) return;
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      line.lineTo(p.dx, p.dy);
    }
    final area = Path.from(line)
      ..lineTo(points.last.dx, baseline)
      ..lineTo(points.first.dx, baseline)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.22));
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  /// The gear as a step line: level while held, straight up or down at a
  /// shift, broken where there is no gear (a pause).
  void _steps(Canvas canvas, List<int?> values, double Function(num) y, {required Color color}) {
    final g = geometry;
    final path = Path();
    int? last;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final x = g.xAt(i);
      if (v == null) {
        last = null;
        continue;
      }
      if (last == null) {
        path.moveTo(x, y(v));
      } else {
        path
          ..lineTo(x, y(last))
          ..lineTo(x, y(v));
      }
      last = v;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeJoin = StrokeJoin.miter,
    );
  }

  void _series(
    Canvas canvas,
    List<int?> values,
    double Function(num) y, {
    required double baseline,
    required Color color,
    required bool fill,
    double width = 1.75,
  }) {
    final g = geometry;
    final line = Path();
    final area = Path();
    var pen = false;
    double? segStartX;
    double lastX = 0;
    void closeArea() {
      if (segStartX != null) {
        area
          ..lineTo(lastX, baseline)
          ..lineTo(segStartX!, baseline)
          ..close();
      }
      segStartX = null;
    }

    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final x = g.xAt(i);
      if (v == null || (!fill && v <= 0)) {
        pen = false;
        closeArea();
        continue;
      }
      final py = y(v);
      if (!pen) {
        line.moveTo(x, py);
        area.moveTo(x, baseline);
        area.lineTo(x, py);
        segStartX = x;
      } else {
        line.lineTo(x, py);
        area.lineTo(x, py);
      }
      lastX = x;
      pen = true;
    }
    closeArea();
    if (fill) canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.16));
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RideChartPainter old) =>
      old.chart != chart ||
      old.scrub != scrub ||
      old.style.accent != style.accent ||
      old.geometry.width != geometry.width;
}
