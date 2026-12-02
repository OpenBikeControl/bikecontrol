import 'package:flutter/foundation.dart';

/// The rider's trainer app is connected to the real trainer *as well as*
/// BikeControl being connected to it — typically MyWhoosh listing both
/// "`<trainer>`" and "`<trainer> - BikeControl`", and the rider picking the first.
/// Shifting can't work that way. Detected by the trainer's
/// `ForeignFtmsControlMonitor` (prop).
@immutable
class TrainerConnectedTwice {
  const TrainerConnectedTwice({
    required this.trainerId,
    required this.trainerName,
    required this.bridgeName,
    required this.appName,
  });

  /// The proxy device that raised it, so only that one clears it.
  final String trainerId;
  final String trainerName;

  /// What BikeControl's virtual trainer is called in the trainer app's list.
  final String bridgeName;

  /// The selected trainer app, null when none is set.
  final String? appName;
}

/// Set while a trainer is connected twice; cleared once the trainer app
/// connects to BikeControl's virtual trainer, or the trainer disconnects.
/// The home banner shows it for as long as it is set.
final ValueNotifier<TrainerConnectedTwice?> trainerConnectedTwiceNotice = ValueNotifier(null);

/// POC copy, English only (not in the ARB files yet).
const String trainerConnectedTwiceTitle = 'Trainer connected twice';

String trainerConnectedTwiceBody(TrainerConnectedTwice n) {
  final app = n.appName ?? 'your trainer app';
  return '$app is connected to "${n.trainerName}" directly, so BikeControl can\'t shift. '
      'In $app, remove "${n.trainerName}" and pair "${n.bridgeName}" instead.';
}
