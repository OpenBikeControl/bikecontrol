import 'dart:async';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/window_size.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/drivetrain/trainer_drivetrain.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The drivetrain and the two buttons that drive it, side by side: the picture
/// takes the width it needs to stay legible and the shift column takes the rest.
///
/// Stacked, this ran to the height of a whole phone screen for a card that says
/// one number. Beside each other the card is as tall as the taller of the two,
/// which is what lets it sit above the settings it belongs to rather than
/// pushing them off the page.
class DrivetrainControls extends StatelessWidget {
  const DrivetrainControls({
    super.key,
    required this.definition,
    this.compact = false,
    this.dim = false,
  });

  final FitnessBikeDefinition definition;

  /// The home screen's version: a smaller number and no ratio line, for a card
  /// that is one link of a chain rather than the whole page.
  final bool compact;

  /// Paired, but not carrying gears right now — see [TrainerDrivetrain.dim].
  final bool dim;

  double get _gearFontSize => compact ? 30 : 44;

  double get _buttonSize => compact ? 36 : 44;

  double get _gap => compact ? 4 : 6;

  /// Smallest tap target a shift button may have (Android's 48 dp guideline).
  static const double _minTarget = 48;

  /// Below this the shift column would take so much of the card that the
  /// drivetrain is squeezed into little over half of it, and the picture is the
  /// point. Same breakpoint the ERG side of this card already uses.
  static const double _sideBySideFrom = Breakpoints.compact;

  @override
  Widget build(BuildContext context) {
    // The home card's compact form keeps its buttons beside the picture at any
    // width: its column is half as wide, so the drivetrain still gets most of
    // the card, and a chain link has no room to grow taller.
    final stacked = !compact && MediaQuery.sizeOf(context).width < _sideBySideFrom;
    return AnimatedBuilder(
      animation: Listenable.merge([definition.currentGear, definition.gearRatio, definition.gearRatios]),
      builder: (context, _) => stacked ? _stacked(context) : _sideBySide(context),
    );
  }

  Widget _sideBySide(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(child: _picture(context)),
      Gap(compact ? 8 : 12),
      _shiftColumn(context),
    ],
  );

  /// The phone layout: the picture across the full width, the shifter under it.
  /// The trainer app sets the gear ([FitnessBikeDefinition.followAppGearRatio]):
  /// −/+ go to the app as shift presses, the way a controller's would, and
  /// the bridge follows the gear the app then sends.
  bool get _followsApp => definition.followAppGearRatio?.call() ?? false;

  /// No virtual front derailleur while the app sets the gear.
  bool get _showsFrontRing => definition.frontShiftEnabled && !_followsApp;

  /// During a Zone mode hold a shift moves the gear for the hand-back.
  bool get _zoneHolds => core.zoneMode.status.value.enforcing;

  void _shiftUp() => _followsApp ? _sendToApp(InGameAction.shiftUp) : definition.shiftUp(keepErg: _zoneHolds);

  void _shiftDown() => _followsApp ? _sendToApp(InGameAction.shiftDown) : definition.shiftDown(keepErg: _zoneHolds);

  void _sendToApp(InGameAction action) {
    unawaited(
      core.actionHandler.performInGameAction(action, source: 'drivetrain').catchError((Object e, StackTrace s) {
        recordError(e, s, context: 'drivetrain ${action.name}');
        return NotHandled('', button: null);
      }),
    );
  }

  Widget _stacked(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TrainerDrivetrain(definition: definition, showGear: false, framed: false, dim: dim),
      const Gap(6),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _shiftButton(
            context,
            icon: LucideIcons.minus,
            filled: false,
            label: context.i18n.actionShiftDown,
            onTap: _shiftDown,
          ),
          const Gap(22),
          _gearNumber(context),
          const Gap(22),
          _shiftButton(
            context,
            icon: LucideIcons.plus,
            filled: true,
            label: context.i18n.actionShiftUp,
            onTap: _shiftUp,
          ),
        ],
      ),
      if (_showsFrontRing) Align(child: _frontRing(context)),
    ],
  );

  Widget _picture(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TrainerDrivetrain(definition: definition, showGear: false, framed: false, dim: dim),
      if (_showsFrontRing) _frontRing(context),
    ],
  );

  /// Shift down on top, the gear between them, shift up below — the order the
  /// buttons had side by side, stood on end.
  Widget _shiftColumn(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _shiftButton(
          context,
          icon: LucideIcons.minus,
          filled: false,
          label: context.i18n.actionShiftDown,
          onTap: _shiftDown,
        ),
        Gap(_gap),
        _gearNumber(context),
        Gap(_gap),
        _shiftButton(
          context,
          icon: LucideIcons.plus,
          filled: true,
          label: context.i18n.actionShiftUp,
          onTap: _shiftUp,
        ),
      ],
    );
  }

  /// The gear, in a box sized for the highest gear the rider can reach.
  ///
  /// Reserved rather than measured per value, so the buttons above and below
  /// hold their place — otherwise the column jumps outwards on 10 and back on
  /// 9, and the target moves under a thumb already on its way down.
  Widget _gearNumber(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Tabular display figures: equal-width digits, so the reserved box is
    // exact for any value of the same length rather than merely close.
    final style = BkNumerals.gear(_gearFontSize, color: cs.foreground, fontWeight: FontWeight.w700);
    final gear = definition.currentGear.value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Text('0' * '${definition.maxGear}'.length, style: style),
            ),
            Text('$gear', style: style),
          ],
        ),
        Text(
          // "2.40" on its own says nothing; the word is what makes it a ratio.
          compact
              ? AppLocalizations.of(context).gearOfMax('${definition.maxGear}')
              : AppLocalizations.of(context).gearOfMaxWithRatio('${definition.maxGear}', _ratio()),
          style: context.typography.caption.copyWith(
            fontWeight: FontWeight.w500,
            color: cs.mutedForeground,
            fontFeatures: BkNumerals.tabular,
          ),
        ),
      ],
    );
  }

  String _ratio() => definition.gearRatio.value.toStringAsFixed(2);

  Widget _frontRing(BuildContext context) => FrontRingToggle(definition: definition);

  Widget _shiftButton(
    BuildContext context, {
    required IconData icon,
    required bool filled,
    required String label,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    // The variant's own padding on top of the circle is what stretched this
    // column past the picture beside it, so the padding is only what it takes
    // to make the whole button a 48 px target around the smaller circle.
    final pad = ((_minTarget - _buttonSize) / 2).clamp(2.0, double.infinity);
    return Semantics(
      container: true,
      button: true,
      label: label,
      child: _ghost(cs, pad, icon: icon, filled: filled, onTap: onTap),
    );
  }

  Widget _ghost(
    ColorScheme cs,
    double pad, {
    required IconData icon,
    required bool filled,
    required VoidCallback onTap,
  }) {
    return Button.ghost(
      style: ButtonStyle.ghost().withPadding(padding: EdgeInsets.all(pad)),
      onPressed: () {
        onTap();
        HapticFeedback.selectionClick();
      },
      child: Container(
        width: _buttonSize,
        height: _buttonSize,
        decoration: BoxDecoration(
          color: filled ? cs.primary : cs.muted,
          shape: BoxShape.circle,
          border: filled ? null : Border.all(color: cs.border, width: 2),
        ),
        child: Icon(
          icon,
          size: compact ? 18 : 22,
          color: filled ? cs.primaryForeground : cs.mutedForeground,
        ),
      ),
    );
  }
}

/// Which chainring the drivetrain is on, and a way to change it.
///
/// The rider already has this on a controller button; having it under the
/// picture is what makes a virtual front derailleur checkable from the page
/// that draws one.
class FrontRingToggle extends StatelessWidget {
  const FrontRingToggle({super.key, required this.definition});

  final FitnessBikeDefinition definition;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<FrontRing>(
      valueListenable: definition.frontRing,
      builder: (context, ring, _) {
        final large = ring == FrontRing.large;
        final teeth = large ? definition.largeChainringTeeth : definition.smallChainringTeeth;
        final readout = '${large ? 2 : 1}× · ${teeth}T';
        // Announced as what it does, with the ring it is on as its value; a
        // bare "1× · 34T" said nothing about being a button.
        return Semantics(
          container: true,
          button: true,
          label: context.i18n.a11yChangeChainring,
          value: readout,
          excludeSemantics: true,
          child: ConstrainedBox(
            // A thumb target under the drivetrain, not just the text's height.
            constraints: const BoxConstraints(minHeight: 44),
            child: Button.ghost(
              style: ButtonStyle.ghost().withPadding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              onPressed: () {
                // During a Zone mode hold the ring moves for the hand-back.
                definition.toggleFrontChainring(keepErg: core.zoneMode.status.value.enforcing);
                HapticFeedback.selectionClick();
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    readout,
                    style: context.typography.xSmall.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.mutedForeground,
                      fontFeatures: BkNumerals.tabular,
                    ),
                  ),
                  const Gap(6),
                  Icon(LucideIcons.repeat, size: 13, color: cs.primary),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
