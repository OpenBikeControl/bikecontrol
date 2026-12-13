import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/services/rides/ride_format.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/workout/fit_reader.dart';
import 'package:bike_control/services/workout/past_workout.dart';
import 'package:bike_control/services/workout/sensor_comparison_detail.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/rides/ride_stats.dart';
import 'package:bike_control/widgets/ui/app_theme.dart' show BkComponentThemes;
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Reads [ride]'s `.fit` file and works out [quantity]'s comparison second
/// by second, off the UI isolate (a long ride is many thousand records).
Future<SensorComparisonDetail> loadComparisonDetail(PastWorkout ride, SensorQuantity quantity) async {
  final summary = ride.summary!;
  final bytes = Uint8List.fromList(await core.rides.repository.readBytes(ride));
  return Isolate.run(
    () => SensorComparisonDetail.fromSamples(FitFileReader.decode(bytes, summary: summary).samples, quantity),
  );
}

/// One comparison dug into: both averages, the two lines over time with the
/// difference under them, the difference at each level (is it a fixed
/// offset, or does it grow with power?), and for power each meter's best
/// efforts.
class RideComparisonPage extends StatefulWidget {
  const RideComparisonPage({super.key, required this.ride, required this.quantity, this.load = loadComparisonDetail});

  final PastWorkout ride;
  final SensorQuantity quantity;
  final Future<SensorComparisonDetail> Function(PastWorkout ride, SensorQuantity quantity) load;

  @override
  State<RideComparisonPage> createState() => _RideComparisonPageState();
}

class _RideComparisonPageState extends State<RideComparisonPage> {
  late final Future<SensorComparisonDetail> _detail = widget.load(widget.ride, widget.quantity).catchError((
    Object e,
    StackTrace s,
  ) async {
    await recordError(e, s, context: 'RideComparison.load');
    throw e;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final summary = widget.ride.summary;
    final comparison = summary?.comparisons[widget.quantity];
    final locale = Intl.getCurrentLocale();
    final muted = context.typography.small.copyWith(color: cs.mutedForeground);
    if (summary == null || comparison == null) {
      return Scaffold(
        headers: [BkPageHeader(title: comparisonTitle(widget.quantity, l10n))],
        child: const SizedBox.shrink(),
      );
    }
    final mainName = comparisonMainName(comparison, summary, l10n);
    final secondName = comparison.name ?? l10n.ridesComparisonSecond;
    final unit = comparisonUnit(widget.quantity);
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(BkGroupedSection.inset, 0, BkGroupedSection.inset, 6),
      child: BkGroupedHeader(text),
    );
    Widget caption(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(BkGroupedSection.inset, 6, BkGroupedSection.inset, 0),
      child: Text(text, style: context.typography.caption.copyWith(color: cs.mutedForeground)),
    );

    return Scaffold(
      headers: [BkPageHeader(title: comparisonTitle(widget.quantity, l10n))],
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        child: BkPageColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rideDayTitle(widget.ride.startedAt, l10n, locale),
                      style: context.typography.xLarge.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.4),
                    ),
                    const Gap(4),
                    Text('$mainName · $secondName', style: context.typography.base.copyWith(color: cs.mutedForeground)),
                  ],
                ),
              ),
              RideSensorComparison(comparison: comparison, mainName: mainName),
              FutureBuilder<SensorComparisonDetail>(
                future: _detail,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(BkGroupedSection.inset, 24, BkGroupedSection.inset, 0),
                      child: Text(l10n.ridesComparisonLoadFailed, style: muted),
                    );
                  }
                  final detail = snap.data;
                  if (detail == null) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 40),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (!detail.hasPaired) return const SizedBox.shrink();
                  final quantityName = comparisonQuantityName(widget.quantity, l10n);
                  return Column(
                    key: const ValueKey('ride-comparison-detail'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Gap(24),
                      header(l10n.ridesTimeline),
                      _card(
                        context,
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                        child: _ComparisonChart(
                          detail: detail,
                          mainName: mainName,
                          secondName: secondName,
                          unit: unit,
                          title: quantityName,
                          differenceTitle: l10n.ridesComparisonDifference,
                        ),
                      ),
                      if (detail.bands.isNotEmpty) ...[
                        const Gap(24),
                        header(l10n.ridesComparisonByValue(quantityName)),
                        _card(
                          context,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: _Bands(bands: detail.bands, unit: unit),
                        ),
                        caption(l10n.ridesComparisonByValueCaption(quantityName)),
                      ],
                      if (detail.peaks.isNotEmpty) ...[
                        const Gap(24),
                        header(l10n.ridesComparisonPeaks),
                        _card(
                          context,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: _Peaks(peaks: detail.peaks, mainName: mainName, secondName: secondName),
                        ),
                        caption(l10n.ridesComparisonPeaksCaption),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _card(BuildContext context, {required EdgeInsets padding, required Widget child}) {
  final cs = Theme.of(context).colorScheme;
  return Container(
    padding: padding,
    decoration: BoxDecoration(
      color: cs.card,
      borderRadius: BorderRadius.circular(BkComponentThemes.cardRadius),
      boxShadow: bkCardShadow(context),
    ),
    child: child,
  );
}

/// The difference at each level: its share of the ride, both averages, and
/// the difference as a bar either side of zero.
class _Bands extends StatelessWidget {
  const _Bands({required this.bands, required this.unit});

  final List<LevelBand> bands;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final locale = Intl.getCurrentLocale();
    final numbers = context.typography.small.copyWith(fontFeatures: BkNumerals.tabular);
    final mutedNumbers = numbers.copyWith(color: cs.mutedForeground);
    final widest = bands.fold<double>(1, (m, b) => math.max(m, b.differencePct.abs()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final b in bands)
          MergeSemantics(
            key: ValueKey('ride-comparison-band-${b.from}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 5,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text('${b.from}–${b.to} $unit', style: numbers.copyWith(fontWeight: FontWeight.w600)),
                    const Gap(8),
                    Expanded(
                      child: Text(
                        '${formatRideDuration(Duration(seconds: b.seconds))} · Ø ${b.mainAvg} / ${b.secondAvg}',
                        overflow: TextOverflow.ellipsis,
                        style: mutedNumbers,
                      ),
                    ),
                    Text(
                      '${formatComparisonPct(b.differencePct, locale)} %',
                      style: numbers.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                _DivergingBar(
                  fraction: b.differencePct / widest,
                  positive: cs.primary,
                  negative: bkCompareColor(context),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A bar from the middle: right for a plus, left for a minus.
class _DivergingBar extends StatelessWidget {
  const _DivergingBar({required this.fraction, required this.positive, required this.negative});

  /// −1…1.
  final double fraction;
  final Color positive, negative;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = fraction.clamp(-1.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 8,
        child: LayoutBuilder(
          builder: (context, c) {
            final half = c.maxWidth / 2;
            final w = half * f.abs();
            return Stack(
              children: [
                Positioned.fill(child: ColoredBox(color: cs.muted)),
                Positioned(
                  left: f >= 0 ? half : half - w,
                  width: w,
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(color: f >= 0 ? positive : negative.withValues(alpha: 0.7)),
                ),
                Positioned(
                  left: half - 0.5,
                  width: 1,
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(color: cs.mutedForeground),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Best 5 s, 1 min, 5 min and 20 min of each meter, side by side.
class _Peaks extends StatelessWidget {
  const _Peaks({required this.peaks, required this.mainName, required this.secondName});

  final List<PeakPower> peaks;
  final String mainName, secondName;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final locale = Intl.getCurrentLocale();
    final numbers = context.typography.small.copyWith(fontFeatures: BkNumerals.tabular);
    final head = context.typography.xSmall.copyWith(color: cs.mutedForeground, fontWeight: FontWeight.w600);
    String duration(int s) => s < 60 ? '$s s' : '${s ~/ 60} min';
    Widget row(Widget lead, Widget main, Widget second, Widget diff, {Key? key}) => Row(
      key: key,
      children: [
        SizedBox(width: 52, child: lead),
        Expanded(child: main),
        const Gap(8),
        Expanded(child: second),
        SizedBox(
          width: 60,
          child: Align(alignment: AlignmentDirectional.centerEnd, child: diff),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        row(
          const SizedBox.shrink(),
          Text(mainName, style: head, overflow: TextOverflow.ellipsis),
          Text(secondName, style: head, overflow: TextOverflow.ellipsis),
          Text('±', style: head),
        ),
        for (final p in peaks)
          row(
            key: ValueKey('ride-comparison-peak-${p.seconds}'),
            Text(duration(p.seconds), style: numbers.copyWith(color: cs.mutedForeground)),
            Text('${p.mainW} W', style: numbers.copyWith(fontWeight: FontWeight.w600)),
            Text('${p.secondW} W', style: numbers.copyWith(fontWeight: FontWeight.w600)),
            Text('${formatComparisonPct(p.differencePct, locale)} %', style: numbers),
          ),
      ],
    );
  }
}

/// Both lines on one scale, the main one in the accent and the second in
/// [bkCompareColor], and under them the difference (main − second) as bars either side
/// of zero. Hover, or press and drag, reads out a moment.
class _ComparisonChart extends StatefulWidget {
  const _ComparisonChart({
    required this.detail,
    required this.mainName,
    required this.secondName,
    required this.unit,
    required this.title,
    required this.differenceTitle,
  });

  final SensorComparisonDetail detail;
  final String mainName, secondName, unit, title, differenceTitle;

  @override
  State<_ComparisonChart> createState() => _ComparisonChartState();
}

class _ComparisonChartState extends State<_ComparisonChart> {
  int? _scrub;

  static const _left = 34.0;

  void _scrubAt(Offset local, double width) {
    final count = widget.detail.main.length;
    if (count < 2) return;
    final t = ((local.dx - _left) / (width - _left - 4)).clamp(0.0, 1.0);
    final i = (t * (count - 1)).round();
    if (i != _scrub) setState(() => _scrub = i);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style;
    final typography = context.typography;
    final tick = base.merge(typography.xSmall.copyWith(color: cs.mutedForeground, fontFeatures: BkNumerals.tabular));
    final label = base.merge(typography.xSmall.copyWith(fontWeight: FontWeight.w600, color: cs.foreground));
    final unitStyle = base.merge(typography.xSmall.copyWith(fontWeight: FontWeight.w500, color: cs.mutedForeground));
    final legend = typography.xSmall.copyWith(color: cs.foreground);
    final second = bkCompareColor(context);
    Widget swatch(Color c, double h) => Container(
      width: 14,
      height: h,
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(1)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: _left, bottom: 8),
          child: Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  swatch(cs.primary, 2.5),
                  Text(widget.mainName, style: legend),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  swatch(second, 1.5),
                  Text(widget.secondName, style: legend),
                ],
              ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final painter = _ComparisonPainter(
              detail: widget.detail,
              accent: cs.primary,
              second: second,
              grid: cs.border,
              ink: cs.foreground,
              card: cs.card,
              tick: tick,
              label: label,
              unitStyle: unitStyle,
              title: widget.title,
              differenceTitle: widget.differenceTitle,
              unit: widget.unit,
              scrub: _scrub,
              left: _left,
            );
            final canvas = CustomPaint(size: Size(width, _ComparisonPainter.height), painter: painter);
            return Semantics(
              label: '${widget.title}: ${widget.mainName} · ${widget.secondName}',
              image: true,
              child: MouseRegion(
                onHover: (e) => _scrubAt(e.localPosition, width),
                onExit: (_) => setState(() => _scrub = null),
                child: Listener(
                  onPointerDown: (e) => _scrubAt(e.localPosition, width),
                  onPointerMove: (e) => _scrubAt(e.localPosition, width),
                  onPointerUp: (_) => setState(() => _scrub = null),
                  onPointerCancel: (_) => setState(() => _scrub = null),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      canvas,
                      if (_scrub case final i?) _tooltip(context, i, painter, width),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _tooltip(BuildContext context, int i, _ComparisonPainter painter, double width) {
    final cs = Theme.of(context).colorScheme;
    final d = widget.detail;
    final m = d.main[i], s = d.second[i];
    final bold = context.typography.xSmall.copyWith(
      fontWeight: FontWeight.w600,
      color: cs.foreground,
      fontFeatures: BkNumerals.tabular,
    );
    final muted = context.typography.xSmall.copyWith(color: cs.mutedForeground);
    Widget line(Color c, double h, String name, int? v, {Key? key}) => Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: h, margin: const EdgeInsets.only(right: 5), color: c),
        Text(v == null ? '–' : '$v', style: bold),
        Text(' ${widget.unit}  ', style: muted),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 110),
          child: Text(name, style: muted, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
    final x = painter.xAt(i, width);
    final diff = m != null && s != null ? m - s : null;
    return Positioned(
      left: math.min(math.max(0, x + 10), width - 190),
      top: 0,
      child: IgnorePointer(
        child: Container(
          key: const ValueKey('ride-comparison-tooltip'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: cs.muted,
            borderRadius: BorderRadius.circular(10),
            boxShadow: bkCardShadow(context),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(formatRideDuration(Duration(seconds: i * d.stepSeconds)), style: bold),
              line(cs.primary, 2.5, widget.mainName, m),
              line(bkCompareColor(context), 1.5, widget.secondName, s),
              if (diff != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${widget.differenceTitle} ', style: muted),
                    Text('${diff >= 0 ? '+' : '−'}${diff.abs()}', style: bold),
                    Text(' ${widget.unit}', style: muted),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComparisonPainter extends CustomPainter {
  _ComparisonPainter({
    required this.detail,
    required this.accent,
    required this.second,
    required this.grid,
    required this.ink,
    required this.card,
    required this.tick,
    required this.label,
    required this.unitStyle,
    required this.title,
    required this.differenceTitle,
    required this.unit,
    required this.scrub,
    required this.left,
  });

  final SensorComparisonDetail detail;
  final Color accent, second, grid, ink, card;
  final TextStyle tick, label, unitStyle;
  final String title, differenceTitle, unit;
  final int? scrub;
  final double left;

  static const _labelH = 19.0;
  static const _valuesTop = _labelH;
  static const _valuesH = 120.0;
  static const _diffTop = _valuesTop + _valuesH + 14 + _labelH;
  static const _diffH = 64.0;
  static const _axisY = _diffTop + _diffH + 6;
  static const height = _axisY + _labelH + 4;

  double _plotW(double width) => width - left - 4;

  double xAt(int i, double width) {
    final count = detail.main.length;
    return left + (count <= 1 ? 0 : i / (count - 1) * _plotW(width));
  }

  /// The values' scale: from a round floor (heart rate and cadence do not
  /// start at 0) to a round top.
  (double, double) get _range {
    final all = [...detail.main, ...detail.second].whereType<int>().where((v) => v > 0);
    if (all.isEmpty) return (0, 100);
    final power = detail.quantity == SensorQuantity.power;
    final step = power ? 100 : 20;
    final lo = power ? 0.0 : ((all.reduce(math.min) - 5) / step).floor() * step.toDouble();
    final hi = math.max(lo + step * 2, ((all.reduce(math.max)) / step).ceil() * step.toDouble());
    return (lo, hi);
  }

  /// The difference's scale, the same either side of zero.
  double get _diffMax {
    var most = 0;
    for (var i = 0; i < detail.main.length; i++) {
      final m = detail.main[i], s = detail.second[i];
      if (m != null && s != null) most = math.max(most, (m - s).abs());
    }
    final step = detail.quantity == SensorQuantity.power ? 10 : 2;
    return math.max(step * 2, (most / step).ceil() * step).toDouble();
  }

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
    final w = size.width;
    final plotW = _plotW(w);
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final (lo, hi) = _range;
    double y(num v) => _valuesTop + _valuesH - ((v - lo) / (hi - lo)).clamp(0, 1) * _valuesH;
    for (final v in [lo, (lo + hi) / 2, hi]) {
      canvas.drawLine(Offset(left, y(v)), Offset(left + plotW, y(v)), gridPaint);
      _text(canvas, '${v.round()}', tick, Offset(left - 6, y(v) + 5), align: TextAlign.right);
    }
    _text(
      canvas,
      title,
      label,
      Offset(left, _valuesTop - 6),
      tail: TextSpan(text: ' · $unit', style: unitStyle),
    );
    _line(canvas, detail.main, y, w, color: accent, width: 1.75);
    _line(canvas, detail.second, y, w, color: second, width: 1.1);

    // The difference: bars up for a plus, down for a minus.
    final dMax = _diffMax;
    final zero = _diffTop + _diffH / 2;
    double dy(num v) => zero - (v / dMax).clamp(-1, 1) * _diffH / 2;
    for (final v in [-dMax, 0.0, dMax]) {
      canvas.drawLine(
        Offset(left, dy(v)),
        Offset(left + plotW, dy(v)),
        v == 0
            ? (Paint()
                ..color = ink.withValues(alpha: 0.5)
                ..strokeWidth = 1)
            : gridPaint,
      );
      final t = v == 0 ? '0' : '${v > 0 ? '+' : '−'}${v.abs().round()}';
      _text(canvas, t, tick, Offset(left - 6, dy(v) + 5), align: TextAlign.right);
    }
    _text(
      canvas,
      differenceTitle,
      label,
      Offset(left, _diffTop - 8),
      tail: TextSpan(text: ' · $unit', style: unitStyle),
    );
    final count = detail.main.length;
    final barW = count <= 1 ? 2.0 : math.max(1.0, plotW / (count - 1) * 0.7);
    final up = Paint()..color = accent.withValues(alpha: 0.75);
    final down = Paint()..color = second.withValues(alpha: 0.75);
    for (var i = 0; i < count; i++) {
      final m = detail.main[i], s = detail.second[i];
      if (m == null || s == null || m == s) continue;
      final x = xAt(i, w);
      final d = m - s;
      canvas.drawRect(
        Rect.fromLTRB(x - barW / 2, math.min(zero, dy(d)), x + barW / 2, math.max(zero, dy(d))),
        d > 0 ? up : down,
      );
    }

    // Time axis.
    canvas.drawLine(
      Offset(left, _axisY),
      Offset(left + plotW, _axisY),
      Paint()
        ..color = ink.withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );
    final totalMin = count * detail.stepSeconds / 60;
    final every = totalMin <= 20
        ? 5
        : totalMin <= 60
        ? 10
        : totalMin <= 150
        ? 30
        : 60;
    for (var m = 0; m <= totalMin; m += every) {
      final i = (m * 60 / detail.stepSeconds).clamp(0, math.max(0, count - 1)).toDouble();
      final x = left + (count <= 1 ? 0 : i / (count - 1) * plotW);
      final last = m + every > totalMin;
      _text(
        canvas,
        last && m > 0 ? '$m min' : '$m',
        tick,
        Offset(x, _axisY + 15),
        align: m == 0 ? TextAlign.left : (last ? TextAlign.right : TextAlign.center),
      );
    }

    if (scrub case final i?) {
      final x = xAt(i, w);
      canvas.drawLine(
        Offset(x, _valuesTop),
        Offset(x, _axisY),
        Paint()
          ..color = ink.withValues(alpha: 0.5)
          ..strokeWidth = 1,
      );
      void dot(int? v, Color c) {
        if (v == null) return;
        canvas.drawCircle(Offset(x, y(v)), 5, Paint()..color = card);
        canvas.drawCircle(Offset(x, y(v)), 4, Paint()..color = c);
      }

      dot(detail.second[i], second);
      dot(detail.main[i], accent);
    }
  }

  void _line(
    Canvas canvas,
    List<int?> values,
    double Function(num) y,
    double w, {
    required Color color,
    required double width,
  }) {
    final path = Path();
    var pen = false;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        pen = false;
        continue;
      }
      final p = Offset(xAt(i, w), y(v));
      pen ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
      pen = true;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ComparisonPainter old) =>
      old.detail != detail || old.scrub != scrub || old.accent != accent || old.ink != ink;
}
