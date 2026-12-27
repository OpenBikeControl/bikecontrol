import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/host_platform.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:media_key_detector/media_key_detector.dart';
import 'package:prop/utils/shared.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'smtc_stub.dart' if (dart.library.io) 'package:smtc_windows/smtc_windows.dart';

/// Volume keys are only seen as a change in system volume. At 0 % or 100 %
/// a press in that direction changes nothing and the button is lost, so the
/// starting volume is kept at least this far from either end.
const double _volumeHeadroom = 0.1;

/// Volume reported back after [FlutterVolumeController.setVolume] may differ
/// by float rounding; anything closer than this is not a key press.
const double _volumeTolerance = 0.005;

@visibleForTesting
double volumeWithHeadroom(double volume) => volume.clamp(_volumeHeadroom, 1 - _volumeHeadroom);

@visibleForTesting
bool isVolumeKeyChange(double volume, double lastVolume) => (volume - lastVolume).abs() >= _volumeTolerance;

class MediaKeyHandler {
  MediaKeyHandler({Future<void> Function()? restoreAudioSession})
    : _restoreAudioSession = restoreAudioSession ?? _defaultRestoreAudioSession;

  final Future<void> Function() _restoreAudioSession;

  final ValueNotifier<bool> isMediaKeyDetectionEnabled = ValueNotifier(false);

  bool _smtcInitialized = false;
  double? _lastVolume;

  /// The volume listener reports the current volume as soon as it is
  /// registered. Until that arrives it is not known to work: a refused
  /// registration never reaches the stream.
  bool _volumeListenerWorks = false;
  bool _retryingVolumeListener = false;
  SMTCWindows? _smtc;

  void initialize() {
    isMediaKeyDetectionEnabled.addListener(() async {
      if (!isMediaKeyDetectionEnabled.value) {
        FlutterVolumeController.removeListener();
        _lastVolume = null;
        _volumeListenerWorks = false;
        if (Platform.isWindows) {
          _smtc?.disableSmtc();
        } else {
          mediaKeyDetector.setIsPlaying(isPlaying: false);
          mediaKeyDetector.removeListener(_onMediaKeyDetectedListener);
        }
        final hidDevice = core.connection.controllerDevices.firstOrNullWhere(
          (e) => e is HidDevice && e.isMediaRemote,
        );
        if (hidDevice != null) {
          core.connection.disconnect(hidDevice, persistForget: false, forget: false);
        }
      } else {
        _ensureHidDevice();
        _listenToVolume();
        if (Platform.isWindows) {
          if (!_smtcInitialized) {
            _smtcInitialized = true;
            await SMTCWindows.initialize();
          }

          _smtc = SMTCWindows(
            metadata: const MusicMetadata(
              title: 'BikeControl Media Key Handler',
              album: 'BikeControl',
              albumArtist: 'BikeControl',
              artist: 'BikeControl',
            ),
            // Timeline info for the OS media player
            timeline: const PlaybackTimeline(
              startTimeMs: 0,
              endTimeMs: 1000,
              positionMs: 0,
              minSeekTimeMs: 0,
              maxSeekTimeMs: 1000,
            ),
            config: const SMTCConfig(
              fastForwardEnabled: true,
              nextEnabled: true,
              pauseEnabled: true,
              playEnabled: true,
              rewindEnabled: true,
              prevEnabled: true,
              stopEnabled: true,
            ),
          );
          _smtc!.buttonPressStream.listen(_onMediaKeyPressedListener);
        } else {
          mediaKeyDetector.addListener(_onMediaKeyDetectedListener);
          mediaKeyDetector.setIsPlaying(isPlaying: true);
        }
      }
    });
  }

  void _listenToVolume({void Function()? onRegistered}) {
    FlutterVolumeController.addListener((volume) {
      if (!_volumeListenerWorks) {
        _volumeListenerWorks = true;
        onRegistered?.call();
      }
      _onVolumeChanged(volume);
    });
  }

  void _onVolumeChanged(double volume) {
    if (_lastVolume == null) {
      // Windows: a mapped volume key is reverted, so the volume never
      // moves away from 0 % / 100 % on its own once it's there.
      _lastVolume = Platform.isWindows ? volumeWithHeadroom(volume) : volume;
      if (_lastVolume != volume) {
        FlutterVolumeController.setVolume(_lastVolume!);
      }
      return;
    }
    if (isVolumeKeyChange(volume, _lastVolume!)) {
      final bool hasAction;
      if (volume > _lastVolume!) {
        hasAction = _onMediaKeyDetectedListener(MediaKey.volumeUp);
      } else {
        hasAction = _onMediaKeyDetectedListener(MediaKey.volumeDown);
      }
      if (hasAction) {
        // revert volume
        FlutterVolumeController.setVolume(_lastVolume!);
      } else {
        _lastVolume = volume;
      }
    }
  }

  /// iOS can refuse the audio session the volume listener needs, for example
  /// when the app starts in the background. Volume presses then stay unseen,
  /// so registering is tried again each time the app comes to the foreground.
  Future<void> onAppResumed() async {
    if (!HostPlatform.isIOS || !_needsVolumeListener || _retryingVolumeListener) return;
    _retryingVolumeListener = true;
    try {
      // Throws while iOS still refuses the session. It is also answered after
      // a registration that is still on its way; the extra turn lets that one
      // deliver its first volume, so it is not repeated.
      await FlutterVolumeController.getVolume();
      await Future<void>.delayed(Duration.zero);
      if (!_needsVolumeListener) return;
      _listenToVolume(onRegistered: () => unawaited(_restoreAudioSessionAfterRetry()));
    } catch (e, s) {
      recordError(e, s, context: 'MediaKeyHandler.onAppResumed');
    } finally {
      _retryingVolumeListener = false;
    }
  }

  bool get _needsVolumeListener => isMediaKeyDetectionEnabled.value && !_volumeListenerWorks;

  /// Registering switches the audio session to a category that is silenced in
  /// the background. At startup the keep-alive configures its own afterwards;
  /// after a retry it is already running and has to get it back, or iOS
  /// suspends the app and the trainer app loses its connection.
  Future<void> _restoreAudioSessionAfterRetry() async {
    try {
      await _restoreAudioSession();
    } catch (e, s) {
      recordError(e, s, context: 'MediaKeyHandler.restoreAudioSession');
    }
  }

  static Future<void> _defaultRestoreAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(SharedLogic.keepAliveSessionConfiguration);
  }

  HidDevice _ensureHidDevice() {
    final hidDevice = HidDevice('Bluetooth Media Remote', uniqueId: HidDevice.mediaRemoteId);
    final existing = core.connection.controllerDevices.firstOrNullWhere(
      (e) => e is HidDevice && e.uniqueId == hidDevice.uniqueId,
    );
    if (existing is HidDevice) {
      return existing;
    }
    core.connection.addDevices([hidDevice]);
    return hidDevice;
  }

  bool _onMediaKeyDetectedListener(MediaKey mediaKey) {
    final availableDevice = _ensureHidDevice();

    final keyPressed = mediaKey.name;

    final button = availableDevice.getOrAddButton(
      keyPressed,
      () => ControllerButton(
        keyPressed,
        icon: switch (mediaKey) {
          MediaKey.playPause => LucideIcons.play,
          MediaKey.fastForward => LucideIcons.skipForward,
          MediaKey.rewind => LucideIcons.skipBack,
          MediaKey.volumeUp => LucideIcons.volume2,
          MediaKey.volumeDown => LucideIcons.volume1,
        },
      ),
    );

    // Send press followed by release. HidDevice has supportsLongPress: false,
    // so the action is only executed via the release path
    // (_handleButtonsReleased → _handleSingleButtonTap → performClick).
    availableDevice.handleButtonsClicked([button]);
    availableDevice.handleButtonsClicked([]);

    return core.actionHandler.supportedApp?.keymap.hasAnyMappedAction(button) == true;
  }

  bool _onMediaKeyPressedListener(PressedButton mediaKey) {
    return _onMediaKeyDetectedListener(switch (mediaKey) {
      PressedButton.play => MediaKey.playPause,
      PressedButton.pause => MediaKey.playPause,
      PressedButton.next => MediaKey.fastForward,
      PressedButton.previous => MediaKey.rewind,
      PressedButton.stop => MediaKey.playPause,
      PressedButton.fastForward => MediaKey.fastForward,
      PressedButton.rewind => MediaKey.rewind,
      PressedButton.record => throw UnimplementedError(),
      PressedButton.channelUp => MediaKey.volumeUp,
      PressedButton.channelDown => MediaKey.volumeDown,
    });
  }
}
