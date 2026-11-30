/// Where a ride went outside BikeControl through an account the rider
/// connected (Strava, intervals.icu), kept in the ride's sidecar so the
/// history can link to it and a second upload is not offered as new.
class RideUploadRecord {
  const RideUploadRecord({required this.state, this.activityUrl, this.uploadId});

  /// `ready`, `duplicate` (already there: still a success), `processing`
  /// (Strava still working on it) or `failed`.
  final String state;

  /// The activity on the service, when it told us which one.
  final String? activityUrl;

  /// Strava's upload id while it is still processing.
  final String? uploadId;

  bool get isDone => state == 'ready' || state == 'duplicate';

  Map<String, Object?> toJson() => {
    'state': state,
    if (activityUrl case final url?) 'activityUrl': url,
    if (uploadId case final id?) 'uploadId': id,
  };

  static RideUploadRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final state = raw['state'];
    if (state is! String) return null;
    return RideUploadRecord(
      state: state,
      activityUrl: raw['activityUrl'] as String?,
      uploadId: raw['uploadId'] as String?,
    );
  }

  static Map<String, RideUploadRecord> mapFromJson(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.key is String)
          if (fromJson(e.value) case final record?) e.key as String: record,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is RideUploadRecord &&
      other.state == state &&
      other.activityUrl == activityUrl &&
      other.uploadId == uploadId;

  @override
  int get hashCode => Object.hash(state, activityUrl, uploadId);
}
