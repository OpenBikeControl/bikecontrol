import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';
import 'package:prop/prop.dart' show Logger;

/// Keeps the trainer app's own gear display on the trainer's own gear while
/// the rider rides the trainer's gears ([FitnessBikeDefinition.trainerGearsInEffect]).
///
/// The app (Zwift) cannot be told a gear, only sent shift presses. It reports
/// the gear it is in through the ratio it sends ([FitnessBikeDefinition.appGear]),
/// so this presses one step at a time towards the target and waits for that
/// report before the next: closed loop, so the app's gear lands on the right
/// number instead of drifting with every missed press or range end.
class TrainerGearAppSync {
  TrainerGearAppSync({
    required this.definition,
    required this.active,
    required this.press,
    this.answerTimeout = const Duration(milliseconds: 1500),
  }) {
    _listenable = Listenable.merge([
      definition.trainerOwnGear,
      definition.trainerGearsInEffect,
      definition.appGear,
      definition.trainerMode,
    ])..addListener(_step);
    _step();
  }

  final FitnessBikeDefinition definition;

  /// Whether the app is one to steer (Zwift), read on every step.
  final bool Function() active;

  /// Sends one shift press to the app.
  final Future<void> Function({required bool up}) press;

  /// How long to wait for the app to report the gear a press moved it to.
  final Duration answerTimeout;

  /// The app's gear count ([FitnessBikeDefinition.defaultGearRatios]).
  static int get appGearCount => FitnessBikeDefinition.defaultGearRatios.length;

  /// Presses in a row the app did not answer before giving up until the
  /// trainer's gear changes again.
  static const int maxUnanswered = 3;

  late final Listenable _listenable;
  Timer? _waiting;
  int? _pressedFrom;
  int _unanswered = 0;
  TrainerOwnGear? _gaveUpAt;
  bool _disposed = false;

  /// The app gear the trainer's own gear maps to: the same number while the
  /// trainer has no more gears than the app, else spread over the app's range.
  static int targetFor(TrainerOwnGear own) {
    final count = appGearCount;
    if (own.count <= count) return own.index.clamp(1, count);
    return (1 + (own.index - 1) * (count - 1) / (own.count - 1)).round().clamp(1, count);
  }

  void _step() {
    if (_disposed) return;
    final own = definition.shownTrainerOwnGear;
    final current = definition.appGear.value;
    if (own == null || current == null || !active() || definition.trainerMode.value == TrainerMode.ergMode) {
      _cancelWait();
      return;
    }
    if (_pressedFrom != null) {
      // Waiting for the app's answer to the last press.
      if (current == _pressedFrom) return;
      _cancelWait();
      _unanswered = 0;
    }
    if (_gaveUpAt != null) {
      if (own == _gaveUpAt) return;
      _gaveUpAt = null;
    }
    final target = targetFor(own);
    if (current == target) return;
    final up = target > current;
    _pressedFrom = current;
    _waiting = Timer(answerTimeout, _onNoAnswer);
    unawaited(
      press(up: up).catchError((Object e, StackTrace s) {
        Logger.recordError('TrainerGearAppSync: shift press failed', e, s);
      }),
    );
  }

  void _onNoAnswer() {
    _waiting = null;
    _pressedFrom = null;
    _unanswered++;
    if (_unanswered >= maxUnanswered) {
      _unanswered = 0;
      _gaveUpAt = definition.shownTrainerOwnGear;
      Logger.event(
        'Trainer gear sync: the app did not follow $maxUnanswered shift presses (app gear ${definition.appGear.value}); '
        'waiting for the next trainer gear change',
      );
      return;
    }
    _step();
  }

  void _cancelWait() {
    _waiting?.cancel();
    _waiting = null;
    _pressedFrom = null;
  }

  void dispose() {
    _disposed = true;
    _cancelWait();
    _listenable.removeListener(_step);
  }
}
