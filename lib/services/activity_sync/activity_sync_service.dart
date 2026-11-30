import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../workout/past_workout.dart';
import '../workout/ride_upload_record.dart';
import 'activity_sync_api.dart';

/// Strava and intervals.icu: connecting the rider's account (in the browser,
/// through `bikecontrol.app/connect/<service>`), and uploading rides to it, by
/// hand from the ride or automatically once a ride is saved. The tokens live
/// in the backend; this side only knows who is connected.
///
/// Free for everyone, like the rest of ride recording. Needs a BikeControl
/// account, because the connection is stored against it.
class ActivitySyncService extends ChangeNotifier {
  ActivitySyncService({
    required this.api,
    required SharedPreferences prefs,
    required this.isSignedIn,
    required this.openUrl,
    required this.platform,
    required this.readBytes,
    required this.recordUpload,
    required this.onError,
    Future<void> Function(Duration duration)? sleep,
    this.connectPollInterval = const Duration(seconds: 3),
    this.connectTimeout = const Duration(minutes: 5),
    this.processingPollInterval = const Duration(seconds: 2),
    this.processingTimeout = const Duration(seconds: 90),
  }) : _prefs = prefs,
       _sleep = sleep ?? Future<void>.delayed;

  final ActivitySyncApi api;
  final SharedPreferences _prefs;
  final bool Function() isSignedIn;
  final Future<bool> Function(Uri url) openUrl;

  /// `ios`, `android`, `macos`, `windows`, `linux`: Strava hands the consent
  /// to its app on phones.
  final String platform;
  final Future<Uint8List> Function(PastWorkout ride) readBytes;

  /// Writes the upload into the ride's sidecar; returns the updated ride.
  final Future<PastWorkout> Function(PastWorkout ride, ActivityService service, RideUploadRecord record) recordUpload;
  final void Function(Object error, StackTrace stack, String context) onError;
  final Future<void> Function(Duration duration) _sleep;
  final Duration connectPollInterval;
  final Duration connectTimeout;
  final Duration processingPollInterval;
  final Duration processingTimeout;

  ActivityConnections _connections = const ActivityConnections();
  bool _loaded = false;
  final Set<ActivityService> _connecting = {};
  final Set<String> _uploading = {};

  ActivityConnections get connections => _connections;

  /// Whether [connections] came from the backend at least once.
  bool get loaded => _loaded;

  /// Services the backend is set up for (intervals.icu only once its OAuth
  /// app is approved and its secrets are set).
  Iterable<ActivityService> get available => ActivityService.values.where(_connections.available.contains);

  bool isConnected(ActivityService s) => _connections.isConnected(s);

  bool isConnecting(ActivityService s) => _connecting.contains(s);

  bool isUploading(PastWorkout ride, ActivityService s) => _uploading.contains(_key(ride, s));

  static String _key(PastWorkout ride, ActivityService s) => '${ride.fileName}/${s.id}';

  static String _autoKey(ActivityService s) => 'activity_sync_auto_upload_${s.id}';

  /// Every saved ride goes to [s] on its own. On unless the rider turned it
  /// off: connecting is the rider saying they want their rides there.
  bool autoUpload(ActivityService s) => _prefs.getBool(_autoKey(s)) ?? true;

  Future<void> setAutoUpload(ActivityService s, bool enabled) async {
    await _prefs.setBool(_autoKey(s), enabled);
    notifyListeners();
  }

  /// Signed out there is nothing to ask: connections belong to an account.
  Future<void> refresh() async {
    if (!isSignedIn()) {
      if (_connections.connections.isNotEmpty || _loaded) {
        _connections = ActivityConnections(available: _connections.available);
        notifyListeners();
      }
      return;
    }
    try {
      _connections = await api.connections();
      _loaded = true;
      notifyListeners();
    } on ActivitySyncException catch (e, s) {
      if (e.code != 'network') onError(e, s, 'ActivitySync.refresh');
    }
  }

  /// Opens the service's consent page and waits for the connection to show
  /// up (the bikecontrol.app page completes it in the browser). Resolves to
  /// whether it did within [connectTimeout].
  Future<bool> connect(ActivityService s) async {
    if (_connecting.contains(s)) return false;
    _connecting.add(s);
    notifyListeners();
    try {
      final url = await api.connectUrl(s, platform: platform);
      if (!await openUrl(url)) return false;
      var waited = Duration.zero;
      while (waited < connectTimeout) {
        await _sleep(connectPollInterval);
        waited += connectPollInterval;
        // A disconnect while waiting, or a sign-out, ends the wait.
        if (!_connecting.contains(s) || !isSignedIn()) return false;
        await refresh();
        if (isConnected(s)) return true;
      }
      return false;
    } finally {
      _connecting.remove(s);
      notifyListeners();
    }
  }

  /// Stops waiting for a connection the rider abandoned in the browser.
  void cancelConnect(ActivityService s) {
    if (_connecting.remove(s)) notifyListeners();
  }

  Future<void> disconnect(ActivityService s) async {
    _connecting.remove(s);
    await api.disconnect(s);
    await refresh();
  }

  /// Uploads [ride] to [s] and records the outcome on the ride. Waits a while
  /// for Strava to process it; still processing then is recorded as such and
  /// [resume] picks it up later.
  Future<PastWorkout> upload(PastWorkout ride, ActivityService s) async {
    final key = _key(ride, s);
    if (!_uploading.add(key)) return ride;
    notifyListeners();
    try {
      final result = await api.upload(s, await readBytes(ride), rideId: rideIdOf(ride));
      return await _settle(ride, s, result);
    } on ActivitySyncException catch (e) {
      if (e.needsReconnect) unawaited(refresh());
      rethrow;
    } finally {
      _uploading.remove(key);
      notifyListeners();
    }
  }

  /// Checks again on an upload Strava was still processing.
  Future<PastWorkout> resume(PastWorkout ride, ActivityService s) async {
    final uploadId = ride.summary?.uploads[s.id]?.uploadId;
    if (uploadId == null) return upload(ride, s);
    final key = _key(ride, s);
    if (!_uploading.add(key)) return ride;
    notifyListeners();
    try {
      return await _settle(ride, s, await api.uploadStatus(s, uploadId));
    } finally {
      _uploading.remove(key);
      notifyListeners();
    }
  }

  Future<PastWorkout> _settle(PastWorkout ride, ActivityService s, ActivityUploadResult first) async {
    var result = first;
    var current = ride;
    // Strava's upload id goes onto the ride before the wait, so a poll that
    // fails (or the app going away meanwhile) leaves something [resume] can
    // pick up instead of uploading the ride a second time.
    if (result.isProcessing && result.uploadId != null) {
      current = await recordUpload(current, s, RideUploadRecord(state: result.state, uploadId: result.uploadId));
    }
    var waited = Duration.zero;
    while (result.isProcessing && result.uploadId != null && waited < processingTimeout) {
      await _sleep(processingPollInterval);
      waited += processingPollInterval;
      try {
        result = await api.uploadStatus(s, result.uploadId!);
      } on ActivitySyncException catch (e, st) {
        // Still processing as far as we know: the record written above stays.
        if (e.code != 'network') onError(e, st, 'ActivitySync.settle.${s.id}');
        if (e.needsReconnect) unawaited(refresh());
        return current;
      }
    }
    return recordUpload(
      current,
      s,
      RideUploadRecord(state: result.state, activityUrl: result.activityUrl, uploadId: result.uploadId),
    );
  }

  /// A ride was just saved: send it wherever the rider asked for every ride.
  /// Failures stay on the ride (its row offers the upload again); they are
  /// not worth an interruption right after the ride.
  Future<void> onRideSaved(PastWorkout ride) async {
    if (!isSignedIn()) return;
    if (!_loaded) await refresh();
    var current = ride;
    for (final s in ActivityService.values) {
      if (!isConnected(s) || !autoUpload(s)) continue;
      try {
        current = await upload(current, s);
      } on ActivitySyncException catch (e, st) {
        if (e.code != 'network') onError(e, st, 'ActivitySync.autoUpload.${s.id}');
        try {
          current = await recordUpload(current, s, const RideUploadRecord(state: 'failed'));
        } catch (e, st) {
          onError(e, st, 'ActivitySync.autoUpload.${s.id}.record');
        }
      } catch (e, st) {
        onError(e, st, 'ActivitySync.autoUpload.${s.id}');
      }
    }
  }

  /// Stable per ride, so a second upload is recognised as the same ride.
  static String rideIdOf(PastWorkout ride) {
    final name = ride.fileName;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }
}
