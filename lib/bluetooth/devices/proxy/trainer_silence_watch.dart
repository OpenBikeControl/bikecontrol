import 'dart:async';

/// Spots a trainer whose connection still counts as up but that has stopped
/// sending anything mid-ride. Without a disconnect event nothing else would
/// notice: the last power stays on screen and keeps going to the trainer app.
///
/// Only armed while the rider is pedalling and the trainer has been streaming,
/// so a rider who stopped, or a trainer that sleeps afterwards, is no concern.
/// Fires once, and re-arms only after the trainer has streamed again.
class TrainerSilenceWatch {
  TrainerSilenceWatch({
    required void Function() onSilent,
    this.silentTicks = 20,
    this.tick = const Duration(seconds: 1),
    this.minFrames = 10,
  }) : _onSilent = onSilent;

  final void Function() _onSilent;

  /// How many [tick]s without a frame count as silence. Ticks rather than
  /// elapsed time: while the app is suspended neither frames nor ticks arrive,
  /// and that gap says nothing about the trainer.
  final int silentTicks;
  final Duration tick;

  /// Frames in a row, rider pedalling, before silence means anything.
  final int minFrames;

  Timer? _timer;
  int _movingFrames = 0;
  int _ticksSinceFrame = 0;
  bool _silent = false;

  /// True from firing until the next frame.
  bool get isSilent => _silent;

  /// Any frame from the trainer. [moving]: its latest readings show the rider
  /// pedalling.
  void frame({required bool moving}) {
    _silent = false;
    _ticksSinceFrame = 0;
    if (!moving) {
      reset();
      return;
    }
    if (_movingFrames < minFrames) _movingFrames++;
    if (_movingFrames >= minFrames) _timer ??= Timer.periodic(tick, (_) => _onTick());
  }

  void _onTick() {
    if (++_ticksSinceFrame < silentTicks) return;
    reset();
    _silent = true;
    _onSilent();
  }

  /// Disarm, e.g. because the trainer was disconnected.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _movingFrames = 0;
    _ticksSinceFrame = 0;
    _silent = false;
  }
}
