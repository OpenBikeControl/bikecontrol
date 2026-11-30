import 'dart:io';

/// A screenshot BikeControl captured (a button mapped to "Screenshot") while
/// a ride was recording. Only the path is kept: the image stays where the
/// rider's screenshot folder put it.
class RideScreenshot {
  final String path;
  final DateTime takenAt;

  const RideScreenshot({required this.path, required this.takenAt});

  File get file => File(path);

  String get fileName => path.split(RegExp(r'[\\/]')).last;

  Map<String, Object?> toJson() => {'path': path, 'takenAt': takenAt.toUtc().toIso8601String()};

  static RideScreenshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path'];
    final takenAt = raw['takenAt'];
    if (path is! String || takenAt is! String) return null;
    final at = DateTime.tryParse(takenAt);
    if (at == null) return null;
    return RideScreenshot(path: path, takenAt: at);
  }

  static List<RideScreenshot> listFromJson(Object? raw) => [
    if (raw is List)
      for (final e in raw)
        if (fromJson(e) case final s?) s,
  ];

  @override
  bool operator ==(Object other) => other is RideScreenshot && other.path == path && other.takenAt == takenAt;

  @override
  int get hashCode => Object.hash(path, takenAt);
}
