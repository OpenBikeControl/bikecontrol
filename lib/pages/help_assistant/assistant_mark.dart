import 'package:bike_control/utils/reduced_motion.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The help assistant's mark: its own glyph (not the changelog's sparkles),
/// filled with the brand gradient. When it appears a light sweeps across it
/// twice — the "AI" shimmer — and then it rests, so a screen holding it
/// settles and stays quiet. Reduced motion: the gradient, never the sweep.
class AssistantMark extends StatefulWidget {
  const AssistantMark({super.key, this.size = 18});

  final double size;

  static const IconData glyph = LucideIcons.botMessageSquare;

  /// How many times the light crosses the mark when it appears.
  static const int sweeps = 2;
  static const Duration sweepDuration = Duration(milliseconds: 1400);

  @override
  State<AssistantMark> createState() => _AssistantMarkState();
}

class _AssistantMarkState extends State<AssistantMark> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(vsync: this, duration: AssistantMark.sweepDuration);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (prefersReducedMotion(context)) {
      _sweep.value = 1;
    } else {
      _runSweeps();
    }
  }

  Future<void> _runSweeps() async {
    for (var i = 0; i < AssistantMark.sweeps && mounted; i++) {
      await _sweep.forward(from: 0).orCancel.catchError((_) {});
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final start = bkAccentText(context);
    final end = dark ? Color.lerp(BKColor.mainEnd, const Color(0xFFFFFFFF), 0.35)! : BKColor.mainEnd;
    final light = Color.lerp(start, const Color(0xFFFFFFFF), dark ? 0.75 : 0.6)!;
    final icon = Icon(AssistantMark.glyph, size: widget.size, color: const Color(0xFFFFFFFF));
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _sweep,
        child: icon,
        builder: (context, child) {
          // The light band travels from beyond the left edge to beyond the
          // right; at rest (0 or 1) it sits outside and only the gradient shows.
          final t = Curves.easeInOut.transform(_sweep.value);
          final centre = -0.6 + 2.2 * t;
          return ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) {
              final base = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [start, end],
              );
              if (_sweep.value == 0 || _sweep.value == 1) return base.createShader(bounds);
              final stops = [
                (centre - 0.25).clamp(0.0, 1.0),
                centre.clamp(0.0, 1.0),
                (centre + 0.25).clamp(0.0, 1.0),
              ];
              Color at(double s) => Color.lerp(start, end, s)!;
              return LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [start, at(stops[0]), light, at(stops[2]), end],
                stops: [0, stops[0], stops[1], stops[2], 1],
              ).createShader(bounds);
            },
            child: child,
          );
        },
      ),
    );
  }
}
