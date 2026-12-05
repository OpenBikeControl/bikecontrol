import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/openbikecontrol/app_info_reassembler.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_steering_angle.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/trainer_connection.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart' show TrainerConnectionType;
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/apps/openbikecontrol_browser_tile.dart';
import 'package:bike_control/widgets/title.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart' show LogLevel, bytesToHex;
import 'package:shadcn_flutter/shadcn_flutter.dart' show Widget;

/// OpenBikeControl for trainer apps that run in a browser on this computer
/// (Grimpa), through the BikeControl browser extension.
///
/// A browser app reaches controllers only through Web Bluetooth, and a
/// computer's own Bluetooth peripheral is invisible to its own browser. The
/// extension instead adds a virtual "BikeControl" device to the page's
/// `navigator.bluetooth`, and carries its GATT traffic here over a WebSocket on
/// loopback — the trainer app itself is not changed.
///
/// Wire format (binary frames; see `browser_extension/`):
/// * extension → app: one byte naming the characteristic written, then the
///   bytes the page wrote — [channelAppInfo] or [channelHaptic].
/// * app → extension: a Button State notification, as is.
/// Text frames: the app greets with a JSON hello; the extension's `ping`
/// keep-alives (they keep its service worker running) are ignored.
class OpenBikeControlBrowserEmulator extends TrainerConnection implements SteeringAngleSink, GearStateSink {
  OpenBikeControlBrowserEmulator({@visibleForTesting this.port = defaultPort})
    : super(
        title: () => AppLocalizations.current.connectUsingBrowserExtension,
        type: ConnectionMethodType.openBikeControl,
        supportedActions: InGameAction.values,
      );

  /// Fixed: a browser extension has no way to discover a port.
  static const int defaultPort = 36880;

  /// Characteristic tags of the extension's writes.
  static const int channelHaptic = 0x82;
  static const int channelAppInfo = 0x83;

  final int port;

  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(null);

  HttpServer? _server;
  WebSocket? _client;
  final _appInfoReassembler = AppInfoReassembler();

  /// Only browser extensions may connect: a web page could otherwise open
  /// `ws://127.0.0.1` and take the trainer app's place.
  @visibleForTesting
  static bool isAllowedOrigin(String? origin) =>
      origin != null && (origin.startsWith('chrome-extension://') || origin.startsWith('extension://'));

  int? get boundPort => _server?.port;

  Future<void> startServer() async {
    if (_server != null) return;
    isStarted.value = true;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = server;
      server.listen(
        (request) => unawaited(_handleRequest(request)),
        onError: (Object e, StackTrace s) => recordError(e, s, context: 'OBC browser server'),
      );
      debugPrint('OpenBikeControl browser server on 127.0.0.1:${server.port}');
    } catch (e) {
      isStarted.value = false;
      rethrow;
    }
  }

  Future<void> stopServer() async {
    isStarted.value = false;
    final server = _server;
    _server = null;
    await _dropClient();
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final origin = request.headers.value('origin');
    if (!WebSocketTransformer.isUpgradeRequest(request) || !isAllowedOrigin(origin)) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (e, s) {
      recordError(e, s, context: 'OBC browser upgrade');
      return;
    }
    socket.add(
      jsonEncode({'t': 'hello', 'app': 'BikeControl', 'version': packageInfoValue?.version ?? '', 'protocol': 1}),
    );
    // A probe only asks whether BikeControl is there (the extension's device
    // chooser): it must not take the app's place.
    if (request.uri.queryParameters['probe'] == '1') {
      await socket.close(WebSocketStatus.normalClosure);
      return;
    }
    // The newest page wins: a reloaded tab reconnects before the old socket
    // has noticed it is gone.
    await _dropClient();
    _client = socket;
    isConnected.value = true;
    socket.listen(
      (data) {
        if (data is List<int>) onFrame(Uint8List.fromList(data));
      },
      onDone: () => _onClientGone(socket),
      onError: (Object _) => _onClientGone(socket),
      cancelOnError: true,
    );
  }

  @visibleForTesting
  void onFrame(Uint8List frame) {
    if (frame.isEmpty) return;
    final payload = Uint8List.sublistView(frame, 1);
    if (kDebugMode) debugPrint('OBC browser ← ${bytesToHex(frame)}');
    switch (frame[0]) {
      case channelAppInfo:
        final appInfo = _appInfoReassembler.offer(payload);
        if (appInfo == null) return;
        connectedApp.value = appInfo;
        supportedActions = appInfo.supportedButtons.mapNotNull((b) => b.action).toList();
        final trainerApp = core.settings.getTrainerApp();
        if (trainerApp != null) {
          unawaited(core.settings.setObpSupportedButtons(trainerApp.name, appInfo.supportedButtons));
        }
        core.connection.signalNotification(
          AlertNotification(LogLevel.LOGLEVEL_INFO, 'Connected to app: ${appInfo.appId}'),
        );
      case channelHaptic:
        if (payload.isNotEmpty) unawaited(core.obcHaptics.handle(payload));
      default:
        debugPrint('OBC browser: unknown channel ${frame[0]}');
    }
  }

  void _onClientGone(WebSocket socket) {
    if (!identical(socket, _client)) return;
    _client = null;
    final app = connectedApp.value;
    connectedApp.value = null;
    _appInfoReassembler.reset();
    isConnected.value = false;
    if (app != null) {
      core.connection.signalNotification(
        AlertNotification(LogLevel.LOGLEVEL_INFO, 'Disconnected from app: ${app.appId}'),
      );
    }
  }

  Future<void> _dropClient() async {
    final client = _client;
    if (client == null) return;
    _onClientGone(client);
    await client.close(WebSocketStatus.goingAway);
  }

  void _send(Uint8List message) {
    final client = _client;
    if (client == null) return;
    if (kDebugMode) debugPrint('OBC browser → ${bytesToHex(message)}');
    client.add(message);
  }

  @override
  Future<ActionResult> sendAction(KeyPair keyPair, {required bool isKeyDown, required bool isKeyUp}) async {
    final inGameAction = keyPair.inGameAction;
    final button = keyPair.buttons.firstOrNull;
    if (inGameAction == null) {
      return Error('Invalid in-game action for key pair: ${keyPair.label}', button: button);
    }
    if (_client == null) return Error('No browser app connected', button: button);

    final app = connectedApp.value;
    if (app != null && steersByAngleOnly(app, keyPair)) {
      return Success('${inGameAction.title} sent as steering angle', button: button);
    }
    // Without App Info the protocol says to assume every button is supported.
    final supported = app?.supportedButtons ?? OpenBikeProtocolParser.BUTTON_NAMES.values;
    final mapped = supported.filter((b) => b.action == inGameAction).toList();
    if (mapped.isEmpty) return NotHandled('App does not support: ${inGameAction.title}', button: button);

    Uint8List frame(bool pressed) => OpenBikeProtocolParser.encodeButtonState(
      mapped
          .map((b) => ButtonState(b, pressed ? OpenBikeProtocolParser.pressedState(b, keyPair.inGameActionValue) : 0))
          .toList(),
    );
    if (isKeyDown && isKeyUp) {
      _send(frame(true));
      _send(frame(false));
    } else {
      _send(frame(isKeyDown));
    }
    return Success('Sent ${inGameAction.title} button press', button: button);
  }

  @override
  bool get canSendSteeringAngle => _client != null && connectedApp.value != null;

  @override
  Future<void> sendSteeringAngle(int value) async => _send(OpenBikeProtocolParser.encodeSteeringAngleState(value));

  @override
  bool get canSendGearState => canSendSteeringAngle;

  @override
  Future<void> sendGearState(Uint8List message) async => _send(message);

  /// Runs alongside a trainer app on this computer, so no Bridge rides on it.
  @override
  TrainerConnectionType? get virtualShiftingTransport => null;

  @override
  Widget getTile({bool small = false}) => OpenBikeControlBrowserTile(small: small);
}
