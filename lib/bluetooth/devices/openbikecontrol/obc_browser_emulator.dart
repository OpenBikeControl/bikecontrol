import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/openbikecontrol/app_info_reassembler.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_brake.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_look_around.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_steering_angle.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/bluetooth/devices/trainer_connection.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart' show TrainerConnectionType, browserExtensionCarriesBridge;
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/apps/openbikecontrol_browser_tile.dart';
import 'package:bike_control/widgets/title.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/dircon_emulator.dart' show RetrofitMode;
import 'package:prop/prop.dart' show LogLevel, bytesToHex;
import 'package:shadcn_flutter/shadcn_flutter.dart' show Widget;

/// A virtual device the extension can offer besides the BikeControl
/// controller: a trainer bridge reachable over DirCon on [port].
class BrowserBridgeTarget {
  const BrowserBridgeTarget({required this.id, required this.name, required this.services, required this.port});

  final String id;
  final String name;
  final List<String> services;
  final int port;
  Map<String, Object> toJson() => {'id': id, 'name': name, 'services': services, 'kind': 'dircon'};
}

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
/// Text frames: the app greets with a JSON hello naming the virtual devices on
/// offer; the extension's `ping` keep-alives (they keep its service worker
/// running) are ignored.
///
/// BikeControl's trainer bridge (virtual shifting) is offered too: a socket
/// opened with `?target=<bridge id>` is piped as is to that bridge's local
/// DirCon port, and the extension speaks DirCon (GATT over TCP) on it — the
/// same path Zwift and MyWhoosh take to the WiFi bridge.
class OpenBikeControlBrowserEmulator extends TrainerConnection implements SteeringAngleSink, LookAroundSink, BrakeSink, GearStateSink {
  OpenBikeControlBrowserEmulator({
    @visibleForTesting this.port = defaultPort,
    @visibleForTesting List<BrowserBridgeTarget> Function()? bridgeTargets,
  }) : _bridgeTargets = bridgeTargets ?? _runningBridges,
       super(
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
  final List<BrowserBridgeTarget> Function() _bridgeTargets;

  /// The id of the BikeControl controller itself in the hello's device list.
  static const controllerId = 'obc';

  /// Every trainer bridge that serves DirCon right now (WiFi bridge or Proxy
  /// mode — the mode a same-device setup runs in).
  static List<BrowserBridgeTarget> _runningBridges() => [
    for (final proxy in core.connection.proxyDevices)
      if (proxy.emulator.isStarted.value && proxy.emulator.boundPort != null)
        BrowserBridgeTarget(
          id: 'bridge:${proxy.trainerKey}',
          name: proxy.emulator.deviceName?.call() ?? proxy.toString(),
          services: proxy.emulator.composite.serviceUUIDs.map((u) => u.toLowerCase()).toList(),
          port: proxy.emulator.boundPort!,
        ),
  ];

  Map<String, Object> _hello() => {
    't': 'hello',
    'app': 'BikeControl',
    'version': packageInfoValue?.version ?? '',
    'protocol': 2,
    'devices': [
      if (isStarted.value)
        {
          'id': controllerId,
          'name': 'BikeControl',
          'services': [OpenBikeControlConstants.SERVICE_UUID],
          'kind': 'obc',
        },
      for (final bridge in _bridgeTargets()) bridge.toJson(),
    ],
  };

  @override
  final ValueNotifier<AppInfo?> connectedApp = ValueNotifier(null);

  HttpServer? _server;
  WebSocket? _client;

  /// Closes each open pipe to a bridge ([_pipeToBridge]). The server does not
  /// track a socket once it is upgraded, so stopping it leaves these open.
  final Set<void Function()> _bridgePipes = {};
  final _appInfoReassembler = AppInfoReassembler();

  /// BikeControl's extension as the Chrome Web Store installs it (Chrome,
  /// Edge, Brave and the other Chromium browsers all report this origin).
  static const String chromeExtensionOrigin = 'chrome-extension://hfhgbhffhhalfekdonaiillmnjiaochn';

  /// For trying an extension loaded unpacked, whose id differs, against a
  /// release build: `--dart-define=OBC_BROWSER_ANY_EXTENSION=true`.
  static const bool _anyExtensionDefined = bool.fromEnvironment('OBC_BROWSER_ANY_EXTENSION');

  /// Only BikeControl's own browser extension may connect: a web page could
  /// otherwise open `ws://127.0.0.1` and take the trainer app's place, and so
  /// could any other extension the rider has installed. Safari gives every
  /// install of an extension its own origin, so there the scheme is all there
  /// is to check. [anyExtension] takes every extension origin: debug builds,
  /// where the extension is loaded unpacked.
  @visibleForTesting
  static bool isAllowedOrigin(String? origin, {bool anyExtension = kDebugMode || _anyExtensionDefined}) {
    if (origin == null) return false;
    if (origin == chromeExtensionOrigin || origin.startsWith('safari-web-extension://')) return true;
    return anyExtension && (origin.startsWith('chrome-extension://') || origin.startsWith('extension://'));
  }

  int? get boundPort => _server?.port;

  /// What the rider is told when [startServer] failed with [error]. The
  /// server binds one fixed loopback port, so a socket error there means
  /// another program holds it.
  static String startErrorMessage(AppLocalizations l10n, Object error, {int port = defaultPort}) =>
      error is SocketException ? l10n.browserConnectionPortInUse(port) : l10n.browserConnectionStartFailed;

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
    unawaited(moveBridgesToWifi());
  }

  /// A Bridge already running over Bluetooth (the only transport a browser
  /// app's own Bluetooth takes) moves to WiFi, the one the extension reaches —
  /// the rider shouldn't have to find that switch.
  @visibleForTesting
  Future<void> moveBridgesToWifi() async {
    final app = core.settings.getTrainerApp();
    if (app == null || !browserExtensionCarriesBridge(app)) return;
    for (final proxy in core.connection.proxyDevices) {
      if (proxy.retrofitMode.value != RetrofitMode.bluetooth) continue;
      try {
        await proxy.switchRetrofitMode(RetrofitMode.wifi);
      } catch (e, s) {
        recordError(e, s, context: 'Bridge to WiFi for the browser extension');
      }
    }
  }

  Future<void> stopServer() async {
    isStarted.value = false;
    final server = _server;
    _server = null;
    await _dropClient();
    for (final close in _bridgePipes.toList()) {
      close();
    }
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final origin = request.headers.value('origin');
    if (!WebSocketTransformer.isUpgradeRequest(request) || !isAllowedOrigin(origin)) {
      if (WebSocketTransformer.isUpgradeRequest(request)) debugPrint('OBC browser: refused origin $origin');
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
    await acceptSocket(socket, request.uri.queryParameters);
  }

  /// Takes an upgraded [socket] in: greets it, then serves it as a probe, a
  /// bridge pipe or the controller's page, as [query] asks.
  @visibleForTesting
  Future<void> acceptSocket(WebSocket socket, Map<String, String> query) async {
    // Stopped while the upgrade was still pending: the server is gone, so
    // this late socket must not count as a connected page.
    if (_server == null) {
      await socket.close(WebSocketStatus.goingAway);
      return;
    }
    socket.add(jsonEncode(_hello()));
    // A probe only asks whether BikeControl is there (the extension's device
    // chooser): it must not take the app's place.
    if (query['probe'] == '1') {
      await socket.close(WebSocketStatus.normalClosure);
      return;
    }
    final target = query['target'] ?? controllerId;
    if (target != controllerId) {
      await _pipeToBridge(socket, target);
      return;
    }
    // The newest page wins: a reloaded tab reconnects before the old socket
    // has noticed it is gone.
    await _dropClient();
    // Stopped while the old page was being dropped.
    if (_server == null) {
      await socket.close(WebSocketStatus.goingAway);
      return;
    }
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

  /// Pipes [socket] byte for byte to the DirCon port of the bridge [target].
  /// The bridge takes several clients at once, so this never displaces the
  /// trainer app's other connections.
  Future<void> _pipeToBridge(WebSocket socket, String target) async {
    final bridge = _bridgeTargets().firstOrNullWhere((b) => b.id == target);
    if (bridge == null) {
      await socket.close(WebSocketStatus.policyViolation, 'No such device');
      return;
    }
    final Socket tcp;
    try {
      tcp = await Socket.connect(InternetAddress.loopbackIPv4, bridge.port, timeout: const Duration(seconds: 3));
    } catch (e, s) {
      recordError(e, s, context: 'OBC browser bridge dial');
      await socket.close(WebSocketStatus.internalServerError, 'Bridge unreachable');
      return;
    }
    try {
      tcp.setOption(SocketOption.tcpNoDelay, true);
    } catch (e, s) {
      // The pipe still works, only with the default send delay.
      recordError(e, s, context: 'OBC browser bridge tcpNoDelay');
    }
    var closed = false;
    void closeBoth() {
      if (closed) return;
      closed = true;
      _bridgePipes.remove(closeBoth);
      tcp.destroy();
      unawaited(socket.close());
    }

    // Stopped while the bridge was still being dialled.
    if (_server == null) return closeBoth();
    _bridgePipes.add(closeBoth);

    tcp.listen((data) => socket.add(data), onDone: closeBoth, onError: (Object _) => closeBoth(), cancelOnError: true);
    socket.listen(
      (data) {
        if (data is List<int>) tcp.add(data);
      },
      onDone: closeBoth,
      onError: (Object _) => closeBoth(),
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
    if (inGameAction == InGameAction.lookAround) return NotHandled(lookAroundNeedsAnalogInput, button: button);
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
  bool get canSendLookAround => canSendSteeringAngle;

  @override
  Future<void> sendLookAround(int value) async => _send(OpenBikeProtocolParser.encodeLookAroundState(value));

  @override
  bool get canSendBrake => canSendSteeringAngle;

  @override
  Future<void> sendBrake(int value) async => _send(OpenBikeProtocolParser.encodeBrakeState(value));

  @override
  bool get canSendGearState => canSendSteeringAngle;

  @override
  Future<void> sendGearState(Uint8List message) async => _send(message);

  /// The extension reaches the Bridge over loopback DirCon ([_pipeToBridge]),
  /// the transport the WiFi bridge serves.
  @override
  TrainerConnectionType? get virtualShiftingTransport => TrainerConnectionType.wifi;

  @override
  Widget getTile({bool small = false}) => OpenBikeControlBrowserTile(small: small);
}
