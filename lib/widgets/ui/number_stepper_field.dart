import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/ui/bk_icon_button.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// [StepperControl] for a number worth typing: − / + step by [step], and the
/// value between them is a text field taking up to two decimals, with a dot or
/// a comma.
class NumberStepperField extends StatefulWidget {
  const NumberStepperField({
    super.key,
    required this.value,
    this.step = 1,
    required this.min,
    required this.max,
    required this.label,
    this.unit,
    required this.onChanged,
  });

  /// Null while what was typed is no number in range.
  final double? value;
  final double step;
  final double min;
  final double max;

  /// What a screen reader calls the field.
  final String label;

  /// Shown after the number: "cm".
  final String? unit;

  /// The number as it is typed or stepped; null while it is none in range.
  /// Leaving the field brings it into range, so null never lasts.
  final ValueChanged<double?> onChanged;

  @override
  State<NumberStepperField> createState() => _NumberStepperFieldState();
}

class _NumberStepperFieldState extends State<NumberStepperField> {
  late final _controller = TextEditingController(text: _format(widget.value));
  late final _focus = FocusNode()..addListener(_onFocus);

  /// The last number in range, to fall back on.
  late double _last = widget.value ?? widget.min;

  static String _format(double? v) => v == null ? '' : NumberFormat('0.##').format(v);

  static double? _parse(String text) {
    final v = double.tryParse(text.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite ? null : (v * 100).round() / 100;
  }

  bool _inRange(double v) => v >= widget.min && v <= widget.max;

  @override
  void didUpdateWidget(NumberStepperField old) {
    super.didUpdateWidget(old);
    final value = widget.value;
    if (value == null) return;
    _last = value;
    // Not while it is being typed: "62," would lose its comma.
    if (_parse(_controller.text) != value) _controller.text = _format(value);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
    } else {
      _set(_parse(_controller.text) ?? _last);
    }
  }

  void _typed(String text) {
    final v = _parse(text);
    widget.onChanged(v != null && _inRange(v) ? v : null);
  }

  void _set(double v) {
    final next = v.clamp(widget.min, widget.max).toDouble();
    _last = next;
    _controller.text = _format(next);
    if (next != widget.value) widget.onChanged(next);
  }

  void _step(double by) => _set(((_parse(_controller.text) ?? _last) + by).clamp(widget.min, widget.max).toDouble());

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = widget.value;
    final style = context.typography.xSmall.copyWith(fontWeight: FontWeight.w700);
    return Container(
      decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BkIconButton.ghost(
            key: const ValueKey('stepper-minus'),
            label: context.i18n.a11yDecrease,
            icon: const Icon(LucideIcons.minus, size: 14),
            onPressed: value == null || value > widget.min ? () => _step(-widget.step) : null,
          ),
          SizedBox(
            width: widget.unit == null ? 64 : 84,
            child: Semantics(
              label: widget.label,
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                textAlign: TextAlign.center,
                style: style,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                features: [
                  if (widget.unit case final unit?)
                    InputFeature.trailing(Text(unit, style: style.copyWith(color: cs.mutedForeground))),
                ],
                border: Border.all(color: value == null ? cs.destructive : cs.border),
                onChanged: _typed,
                onSubmitted: (_) => _focus.unfocus(),
              ),
            ),
          ),
          BkIconButton.ghost(
            key: const ValueKey('stepper-plus'),
            label: context.i18n.a11yIncrease,
            icon: const Icon(LucideIcons.plus, size: 14),
            onPressed: value == null || value < widget.max ? () => _step(widget.step) : null,
          ),
        ],
      ),
    );
  }
}

/// How many chainrings: one small button each.
class RingCountPicker extends StatelessWidget {
  const RingCountPicker({super.key, required this.counts, required this.value, required this.onChanged});

  final List<int> counts;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      for (final count in counts)
        Semantics(
          selected: count == value,
          child: Button(
            key: ValueKey('ring-count-$count'),
            style: count == value
                ? ButtonStyle.primary(size: ButtonSize.small)
                : ButtonStyle.outline(size: ButtonSize.small),
            onPressed: () => onChanged(count),
            child: Text('$count×'),
          ),
        ),
    ],
  );
}
