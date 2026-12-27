import 'dart:async';
import 'dart:math' show min;

import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/colors.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/bk_status_dot.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

extension ZwiftButtonPresentation on ZwiftButtonState {
  String label(BuildContext context) => switch (phase) {
    ZwiftButtonPhase.active || ZwiftButtonPhase.expiring => context.i18n.zwiftButtonsActive,
    ZwiftButtonPhase.locked => context.i18n.rideControllerLocked,
    ZwiftButtonPhase.hidden => context.i18n.zwiftStatusHidden,
    ZwiftButtonPhase.checking => context.i18n.zwiftStatusChecking,
    ZwiftButtonPhase.verifying => context.i18n.zwiftStatusPending,
    ZwiftButtonPhase.unavailable => context.i18n.zwiftStatusUnknown,
  };

  BkStatusTone get tone => switch (phase) {
    ZwiftButtonPhase.locked => BkStatusTone.danger,
    ZwiftButtonPhase.active => BkStatusTone.success,
    ZwiftButtonPhase.expiring || ZwiftButtonPhase.hidden => BkStatusTone.warning,
    _ => BkStatusTone.neutral,
  };
}

/// Only the clock rebuilds each second. Use an absolute deadline so changing
/// screens or returning from the background cannot restart the countdown.
class ZwiftButtonCountdown extends StatefulWidget {
  const ZwiftButtonCountdown({super.key, required this.deadline, required this.possibleLock});

  final DateTime deadline;
  final bool possibleLock;

  @override
  State<ZwiftButtonCountdown> createState() => _ZwiftButtonCountdownState();
}

class _ZwiftButtonCountdownState extends State<ZwiftButtonCountdown> {
  Timer? _timer;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(ZwiftButtonCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.deadline != oldWidget.deadline) _start();
  }

  int get _remaining => (widget.deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil();

  void _start() {
    _timer?.cancel();
    final initial = _seconds = _remaining;
    if (_seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _seconds = min(initial - timer.tick, _remaining));
      if (_seconds <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_seconds <= 0) return Text(context.i18n.zwiftStatusPending).xSmall.muted;
    final minutes = _seconds ~/ 60;
    final time =
        '${minutes ~/ 60 > 0 ? '${minutes ~/ 60}:' : ''}${(minutes % 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}';
    final label = widget.possibleLock ? context.i18n.zwiftMayLockIn(time) : context.i18n.zwiftCheckIn(time);
    final color = widget.possibleLock
        ? BkStatusColors.of(context).warning
        : Theme.of(context).colorScheme.mutedForeground;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(widget.possibleLock ? LucideIcons.timer : LucideIcons.clock, size: 14, color: color),
        Flexible(
          child: Text(
            label,
            style: context.typography.xSmall.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontFeatures: BkNumerals.tabular,
            ),
          ),
        ),
      ],
    );
  }
}

/// One presentation for the controller details, Ride card and unlock sheet.
class ZwiftButtonStatus extends StatelessWidget {
  const ZwiftButtonStatus({super.key, required this.device, this.compact = false, this.inSheet = false});

  final ZwiftUnlock device;
  final bool compact;
  final bool inSheet;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ZwiftButtonState>(
    valueListenable: device.buttonState,
    builder: (context, state, _) {
      final l = context.i18n;
      final risk = state.phase == ZwiftButtonPhase.expiring;
      final canUnlock = !inSheet && device.requiresZwiftUnlock;
      final urgent = canUnlock && (state.needsUnlock || risk);
      final unknown = !inSheet && !compact && state.phase == ZwiftButtonPhase.unavailable;

      final label = Semantics(
        liveRegion: true,
        child: BkStatusDot(label: state.label(context), tone: state.tone),
      );
      final countdown = state.deadline == null
          ? null
          : ZwiftButtonCountdown(deadline: state.deadline!, possibleLock: risk);

      // Keep the time with its label when there's an action alongside it.
      // Wrap moves the action below both lines at larger text scales.
      final row = Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          if (urgent && countdown != null)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [label, countdown],
            )
          else ...[
            label,
            ?countdown,
          ],
          if (urgent) ZwiftUnlockButton(device: device),
        ],
      );
      if (!unknown) return row;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          row,
          Text(l.zwiftNoSignal).small.muted,
          if (canUnlock) ZwiftStatusLink(label: l.unlock_modeZwift, onPressed: () => device.openUnlockPage(context)),
        ],
      );
    },
  );
}

class ZwiftUnlockButton extends StatelessWidget {
  const ZwiftUnlockButton({super.key, required this.device});

  final ZwiftUnlock device;

  @override
  Widget build(BuildContext context) => BkPillButton(
    horizontalPadding: 16,
    expand: false,
    onPressed: () => device.openUnlockPage(context),
    child: Text(context.i18n.unlock_unlockNow, textAlign: TextAlign.center),
  );
}

/// A quiet action below the status, with a full-height touch target.
class ZwiftStatusLink extends StatelessWidget {
  const ZwiftStatusLink({super.key, required this.label, required this.onPressed, this.icon});

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = bkAccentText(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Button(
        style: const ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(vertical: 8)),
        alignment: Alignment.center,
        leading: icon == null ? null : Icon(icon, size: 16, color: color),
        onPressed: onPressed,
        child: Text(
          label,
          style: context.typography.small.copyWith(color: color, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}
