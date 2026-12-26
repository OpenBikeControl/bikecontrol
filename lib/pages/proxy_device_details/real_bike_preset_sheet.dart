import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/models/bike_drivetrain.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/pages/proxy_device_details/drivetrain_catalog.dart';
import 'package:bike_control/pages/proxy_device_details/gear_ratio_curve.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/ui/number_stepper_field.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:intl/intl.dart' show NumberFormat;
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Opens "Like my bike": the rider picks their crank and cassette, and the
/// gears become those real ratios (see [BikeDrivetrain.applyTo]).
Future<void> showRealBikePresetSheet(
  BuildContext context, {
  required FitnessBikeDefinition definition,
  required ProxyDevice device,
}) async {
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
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 8,
                bottom: 20 + MediaQuery.of(sheetContext).viewInsets.bottom,
              ),
              child: RealBikePresetForm(
                initial: device.activeShiftingConfig.bikeDrivetrain,
                onCancel: () => closeSheet(sheetContext),
                onApply: (drivetrain) async {
                  closeSheet(sheetContext);
                  await applyRealBikeDrivetrain(definition, device, drivetrain);
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Puts [drivetrain]'s gears on the trainer and stores them in [device]'s
/// active shifting config.
Future<void> applyRealBikeDrivetrain(
  FitnessBikeDefinition definition,
  ProxyDevice device,
  BikeDrivetrain drivetrain,
) async {
  final next = drivetrain.applyTo(device.activeShiftingConfig);
  definition.setMaxGear(next.maxGear);
  if (drivetrain.hasFrontRings && !listEquals(definition.chainringTeeth, next.chainringTeeth)) {
    definition.setChainringTeeth(
      next.smallChainringTeeth,
      next.largeChainringTeeth,
      middle: next.middleChainringTeeth,
    );
  }
  if (definition.frontShiftEnabled != next.frontShiftEnabled) {
    definition.setFrontShiftEnabled(next.frontShiftEnabled);
  }
  definition.setGearRatios(next.gearRatios!);
  await core.shiftingConfigs.upsert(next);
}

/// The sheet's content, without the sheet: what the tests pump.
class RealBikePresetForm extends StatefulWidget {
  const RealBikePresetForm({super.key, this.initial, required this.onApply, required this.onCancel});

  final BikeDrivetrain? initial;
  final ValueChanged<BikeDrivetrain> onApply;
  final VoidCallback onCancel;

  @override
  State<RealBikePresetForm> createState() => _RealBikePresetFormState();
}

class _RealBikePresetFormState extends State<RealBikePresetForm> {
  /// Index into [cranksets], or null for custom rings.
  int? _crank = 0;

  /// The custom rings for each number of them, largest first; null while what
  /// is typed is no ring.
  final Map<int, List<double?>> _customRings = {
    1: [42],
    2: [ShiftingConfig.largeChainringDefault, ShiftingConfig.smallChainringDefault],
    3: [50, 39, 30],
  };
  int _ringCount = 2;

  /// In cm; null while what is typed is no wheel.
  double? _wheel = BikeDrivetrain.defaultWheelCircumferenceCm;

  /// A [CassetteOption.id], or null for custom cogs.
  String? _cassette = 'shimano-12-11-34';
  final _cogsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) return;
    _wheel = initial.wheelCircumferenceCm;
    final crank = cranksets.indexWhere((k) => listEquals(k.chainrings, initial.chainrings));
    if (crank >= 0) {
      _crank = crank;
    } else {
      _crank = null;
      _ringCount = initial.chainrings.length;
      _customRings[_ringCount] = List.of(initial.chainrings);
    }
    final cassette = cassettes.where((c) => listEquals(c.cogs, initial.cogs)).firstOrNull;
    _cassette = cassette?.id;
    if (cassette == null) _cogsController.text = initial.cogs.join('-');
  }

  @override
  void dispose() {
    _cogsController.dispose();
    super.dispose();
  }

  /// Null while a ring is not one, or two are the same.
  List<double>? get _rings {
    final crank = _crank;
    if (crank != null) return cranksets[crank].chainrings;
    final custom = _customRings[_ringCount]!;
    final rings = custom.nonNulls.toList();
    return rings.length == custom.length && BikeDrivetrain.validRings(rings) ? rings : null;
  }

  List<int>? get _cogs {
    final id = _cassette;
    if (id != null) return cassettes.firstWhere((c) => c.id == id).cogs;
    return BikeDrivetrain.parseCogs(_cogsController.text);
  }

  BikeDrivetrain? get _drivetrain {
    final rings = _rings;
    final cogs = _cogs;
    final wheel = _wheel;
    if (rings == null || cogs == null || wheel == null) return null;
    return BikeDrivetrain.tryCreate(rings, cogs, wheelCircumferenceCm: wheel);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final drivetrain = _drivetrain;
    final cogs = _cogs;
    final customCogsInvalid =
        _cassette == null &&
        _cogsController.text.trim().isNotEmpty &&
        (cogs == null || BikeDrivetrain.tryCreate(const [42], cogs) == null);
    // "11-34" names a cassette rather than listing it: say so, instead of the
    // general limits.
    final customCogsRange = customCogsInvalid && BikeDrivetrain.looksLikeRange(_cogsController.text);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Gap(12),
        Text(l10n.presetRealBike, style: context.typography.xLarge.copyWith(fontWeight: FontWeight.w700)),
        const Gap(6),
        Text(
          l10n.realBikeSheetIntro,
          style: context.typography.small.copyWith(height: 1.45, color: cs.mutedForeground),
        ),
        const Gap(18),
        _label(context, l10n.realBikeCrankset),
        const Gap(8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < cranksets.length; i++)
              _choice(
                key: ValueKey('real-bike-crank-${cranksets[i].label}'),
                label: cranksets[i].label,
                selected: _crank == i,
                onPressed: () => setState(() => _crank = i),
              ),
            _choice(
              key: const ValueKey('real-bike-crank-custom'),
              label: l10n.realBikeCustom,
              selected: _crank == null,
              onPressed: () => setState(() => _crank = null),
            ),
          ],
        ),
        if (_crank == null) ...[
          const Gap(10),
          _customRingRows(context, l10n),
          if (_rings == null) _error(context, 'real-bike-rings-invalid', l10n.realBikeRingsInvalid),
        ],
        const Gap(18),
        _label(context, l10n.realBikeCassette),
        const Gap(8),
        _cassetteSelect(context, l10n),
        if (_cassette == null) ...[
          const Gap(10),
          Text(l10n.realBikeCustomCogsLabel, style: context.typography.small),
          const Gap(6),
          TextField(
            key: const ValueKey('real-bike-cogs'),
            controller: _cogsController,
            placeholder: const Text('11-12-13-14-15-17-19-21-24-27-30-34'),
            keyboardType: TextInputType.text,
            onChanged: (_) => setState(() {}),
          ),
          if (customCogsInvalid)
            customCogsRange
                ? _error(context, 'real-bike-cogs-range', l10n.realBikeCogsRange)
                : _error(context, 'real-bike-cogs-invalid', l10n.realBikeCogsInvalid),
        ],
        const Gap(18),
        _label(context, l10n.realBikeWheel),
        const Gap(8),
        _numberRow(
          context,
          key: 'real-bike-wheel',
          label: l10n.realBikeWheelCircumference,
          value: _wheel,
          min: BikeDrivetrain.wheelCircumferenceMinCm,
          max: BikeDrivetrain.wheelCircumferenceMaxCm,
          unit: 'cm',
          onChanged: (v) => _wheel = v,
        ),
        const Gap(6),
        Text(
          l10n.realBikeWheelHint,
          style: context.typography.xSmall.copyWith(height: 1.4, color: cs.mutedForeground),
        ),
        if (_wheel == null) _error(context, 'real-bike-wheel-invalid', l10n.realBikeWheelInvalid),
        const Gap(18),
        if (drivetrain != null) ...[
          GearRatioCurveView(ratios: drivetrain.ratios, currentGear: (drivetrain.cogs.length / 2).ceil()),
          const Gap(8),
          Text(
            _summary(context, l10n, drivetrain),
            key: const ValueKey('real-bike-summary'),
            textAlign: TextAlign.center,
            style: context.typography.small.copyWith(color: cs.mutedForeground),
          ),
          const Gap(18),
        ],
        Row(
          spacing: 8,
          children: [
            Expanded(child: Button.outline(onPressed: widget.onCancel, child: Text(l10n.cancel))),
            Expanded(
              child: Button.primary(
                key: const ValueKey('real-bike-apply'),
                onPressed: drivetrain == null ? null : () => widget.onApply(drivetrain),
                child: Text(l10n.realBikeApply),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _label(BuildContext context, String text) => Text(
        text,
        style: context.typography.caption.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
          color: Theme.of(context).colorScheme.mutedForeground,
        ),
      );

  Widget _choice({required Key key, required String label, required bool selected, required VoidCallback onPressed}) =>
      Button(
        key: key,
        style: selected ? ButtonStyle.primary(size: ButtonSize.small) : ButtonStyle.outline(size: ButtonSize.small),
        onPressed: onPressed,
        child: Text(label),
      );

  Widget _error(BuildContext context, String key, String text) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          text,
          key: ValueKey(key),
          style: context.typography.xSmall.copyWith(color: Theme.of(context).colorScheme.destructive),
        ),
      );

  Widget _numberRow(
    BuildContext context, {
    required String key,
    required String label,
    required double? value,
    required double min,
    required double max,
    String? unit,
    required ValueChanged<double?> onChanged,
  }) =>
      Row(
        key: ValueKey(key),
        children: [
          Expanded(child: Text(label, style: context.typography.small)),
          NumberStepperField(
            label: label,
            value: value,
            min: min,
            max: max,
            unit: unit,
            onChanged: (v) => setState(() => onChanged(v)),
          ),
        ],
      );

  Widget _customRingRows(BuildContext context, AppLocalizations l10n) {
    final rings = _customRings[_ringCount]!;
    final large = ('real-bike-large', l10n.realBikeLargeRing);
    final small = ('real-bike-small', l10n.realBikeSmallRing);
    final rows = switch (_ringCount) {
      1 => [('real-bike-single', l10n.realBikeSingleRing)],
      2 => [large, small],
      _ => [large, ('real-bike-middle', l10n.realBikeMiddleRing), small],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          children: [
            Expanded(child: Text(l10n.chainringCount, style: context.typography.small)),
            RingCountPicker(
              counts: const [1, 2, 3],
              value: _ringCount,
              onChanged: (v) => setState(() => _ringCount = v),
            ),
          ],
        ),
        for (final (i, (key, label)) in rows.indexed)
          _numberRow(
            context,
            key: key,
            label: label,
            value: rings[i],
            min: ShiftingConfig.chainringTeethMin,
            max: ShiftingConfig.chainringTeethMax,
            onChanged: (v) => rings[i] = v,
          ),
        Text(
          l10n.realBikeRingsHint,
          style: context.typography.xSmall.copyWith(
            height: 1.4,
            color: Theme.of(context).colorScheme.mutedForeground,
          ),
        ),
      ],
    );
  }

  Widget _cassetteSelect(BuildContext context, AppLocalizations l10n) {
    const custom = '__custom__';
    String labelFor(String id) {
      if (id == custom) return l10n.realBikeCustom;
      final c = cassettes.firstWhere((c) => c.id == id);
      return '${c.label} · ${l10n.realBikeSpeeds(c.speeds)}';
    }

    final speeds = cassettes.map((c) => c.speeds).toSet().toList()..sort((a, b) => b.compareTo(a));
    return Select<String>(
      key: const ValueKey('real-bike-cassette'),
      value: _cassette ?? custom,
      popup: SelectPopup(
        items: SelectItemList(
          children: [
            for (final s in speeds)
              SelectGroup(
                headers: [SelectLabel(child: Text(l10n.realBikeSpeeds(s)))],
                children: [
                  for (final c in cassettes.where((c) => c.speeds == s))
                    SelectItemButton<String>(value: c.id, child: Text(c.label)),
                ],
              ),
            SelectItemButton<String>(value: custom, child: Text(l10n.realBikeCustom)),
          ],
        ),
      ).call,
      itemBuilder: (context, id) => Text(labelFor(id)),
      onChanged: (id) {
        if (id == null) return;
        setState(() => _cassette = id == custom ? null : id);
      },
    );
  }

  String _summary(BuildContext context, AppLocalizations l10n, BikeDrivetrain d) {
    final fmt = NumberFormat('0.00', Localizations.localeOf(context).toString());
    // Word joiners keep "1,47–4,55" on one line: a line may break after an
    // en dash, which split a range in the narrower locales.
    String range(double ring) =>
        '${fmt.format(d.ratioOf(ring, d.cogs.last))}\u2060–\u2060${fmt.format(d.ratioOf(ring, d.cogs.first))}';
    final gears = d.cogs.length;
    return switch (d.chainrings) {
      [final large, final middle, final small] =>
        l10n.realBikeSummaryTriple(gears, range(small), range(middle), range(large)),
      [final large, final small] => l10n.realBikeSummaryDouble(gears, range(small), range(large)),
      _ => l10n.realBikeSummary(gears, range(d.chainrings.single)),
    };
  }
}
