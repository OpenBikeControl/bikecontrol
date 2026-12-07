// OpenBikeControl for a browser trainer app on this computer (Grimpa): the
// BikeControl browser extension gives the page a virtual "BikeControl"
// Bluetooth device and carries its traffic over a loopback WebSocket.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart' show TrainerConnectionType;
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../integration/harness/test_env.dart';

KeyPair _shiftUp() => KeyPair(
  buttons: [ControllerButton('browserShiftUp', action: InGameAction.shiftUp)],
  physicalKey: null,
  logicalKey: null,
  inGameAction: InGameAction.shiftUp,
);

Future<void> main() async {
  await IntegrationEnv.setUp();

  late OpenBikeControlBrowserEmulator emulator;
  late Uri url;
  final sockets = <WebSocket>[];

  Future<(WebSocket, StreamQueue)> connect({String origin = 'chrome-extension://abcdef', bool probe = false}) async {
    final socket = await WebSocket.connect(probe ? '$url?probe=1' : url.toString(), headers: {'Origin': origin});
    sockets.add(socket);
    final queue = StreamQueue(socket);
    return (socket, queue);
  }

  setUp(() async {
    emulator = OpenBikeControlBrowserEmulator(port: 0);
    await emulator.startServer();
    url = Uri.parse('ws://127.0.0.1:${emulator.boundPort}');
  });

  tearDown(() async {
    for (final socket in sockets) {
      await socket.close();
    }
    sockets.clear();
    await emulator.stopServer();
  });

  test('only BikeControl\'s browser extension may connect, not web pages or other extensions', () async {
    bool release(String? origin) => OpenBikeControlBrowserEmulator.isAllowedOrigin(origin, anyExtension: false);
    expect(release(OpenBikeControlBrowserEmulator.chromeExtensionOrigin), isTrue);
    expect(release('safari-web-extension://ABC-123'), isTrue);
    expect(release('chrome-extension://abc'), isFalse, reason: 'another extension');
    expect(release('extension://abc'), isFalse);
    expect(release('https://evil.example'), isFalse);
    expect(release(null), isFalse);
    // Debug builds take an extension loaded unpacked, whatever its id.
    expect(OpenBikeControlBrowserEmulator.isAllowedOrigin('chrome-extension://abc', anyExtension: true), isTrue);
    expect(OpenBikeControlBrowserEmulator.isAllowedOrigin('https://evil.example', anyExtension: true), isFalse);
    await expectLater(connect(origin: 'https://evil.example'), throwsA(isA<WebSocketException>()));
    expect(emulator.isConnected.value, isFalse);
  });

  test('greets the extension and counts it as connected', () async {
    final (_, queue) = await connect();
    final hello = jsonDecode(await queue.next as String) as Map<String, dynamic>;
    expect(hello['t'], 'hello');
    expect(hello['app'], 'BikeControl');
    await IntegrationEnv.waitFor(() => emulator.isConnected.value, description: 'connected');
  });

  test('a probe only asks whether BikeControl is there', () async {
    final (_, queue) = await connect(probe: true);
    expect(jsonDecode(await queue.next as String)['t'], 'hello');
    expect(await queue.hasNext, isFalse, reason: 'closed after the hello');
    expect(emulator.isConnected.value, isFalse);
  });

  test("takes the page's App Information written to its characteristic", () async {
    final (socket, _) = await connect();
    final info = OpenBikeProtocolParser.encodeAppInfo(
      appId: 'grimpa',
      appVersion: '1.0',
      supportedButtons: [OpenBikeProtocolParser.BUTTON_NAMES[0x01]!, OpenBikeProtocolParser.BUTTON_NAMES[0x02]!],
    );
    socket.add([OpenBikeControlBrowserEmulator.channelAppInfo, ...info]);
    await IntegrationEnv.waitFor(() => emulator.connectedApp.value != null, description: 'app info');
    expect(emulator.connectedApp.value!.appId, 'grimpa');
    expect(emulator.supportedActions, [InGameAction.shiftUp, InGameAction.shiftDown]);
  });

  test('a press goes out as a Button State notification', () async {
    final (_, queue) = await connect();
    await queue.next; // hello
    await IntegrationEnv.waitFor(() => emulator.isConnected.value, description: 'connected');

    final result = await emulator.sendAction(_shiftUp(), isKeyDown: true, isKeyUp: true);

    expect(result, isA<Success>());
    expect(await queue.next, [0x01, 0x01, 0x01]);
    expect(await queue.next, [0x01, 0x01, 0x00]);
  });

  test('nothing to send to without a page', () async {
    final result = await emulator.sendAction(_shiftUp(), isKeyDown: true, isKeyUp: true);
    expect(result, isA<Error>());
  });

  test('the page leaving: not connected any more', () async {
    final (socket, _) = await connect();
    await IntegrationEnv.waitFor(() => emulator.isConnected.value, description: 'connected');
    await socket.close();
    await IntegrationEnv.waitFor(() => !emulator.isConnected.value, description: 'disconnected');
  });

  test('a reloaded page takes over from the old one', () async {
    final (_, oldQueue) = await connect();
    await oldQueue.next; // hello
    final (_, newQueue) = await connect();
    await newQueue.next; // hello
    expect(await oldQueue.hasNext, isFalse, reason: 'the old page was let go');
    expect(emulator.isConnected.value, isTrue);
  });

  test('stopped while a page was still being let in: the late page is closed, not connected', () async {
    // The page's socket as the server holds it once its upgrade is through.
    final upgrades = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upgrades.close(force: true));
    final pageSide = WebSocket.connect('ws://127.0.0.1:${upgrades.port}');
    final serverSide = await WebSocketTransformer.upgrade(await upgrades.first);
    final page = await pageSide;
    sockets.add(page);
    final queue = StreamQueue(page);

    await emulator.stopServer();
    await emulator.acceptSocket(serverSide, const {});

    expect(emulator.isConnected.value, isFalse);
    expect(await queue.hasNext, isFalse, reason: 'closed without a hello');
    final result = await emulator.sendAction(_shiftUp(), isKeyDown: true, isKeyUp: true);
    expect(result, isA<Error>());
  });

  test('a port another program holds: the rider gets a sentence, not the raw error', () async {
    final second = OpenBikeControlBrowserEmulator(port: emulator.boundPort!);
    Object? error;
    try {
      await second.startServer();
    } catch (e) {
      error = e;
    }
    expect(error, isA<SocketException>());
    expect(second.isStarted.value, isFalse);

    final l10n = AppLocalizations.current;
    final message = OpenBikeControlBrowserEmulator.startErrorMessage(l10n, error!, port: second.port);
    expect(message, contains('${second.port}'));
    expect(message, isNot(contains('$error')));
    expect(
      OpenBikeControlBrowserEmulator.startErrorMessage(l10n, StateError('other')),
      isNot(contains('${OpenBikeControlBrowserEmulator.defaultPort}')),
    );
  });

  test('carries the Bridge, so Virtual Shifting has a transport with it alone', () {
    expect(emulator.virtualShiftingTransport, TrainerConnectionType.wifi);
    expect(core.logic.preferredBridgeTransport([emulator]), TrainerConnectionType.wifi);
  });

  group('trainer bridge', () {
    late ServerSocket bridge;
    late OpenBikeControlBrowserEmulator withBridge;
    final bridgeClients = <Socket>[];

    setUp(() async {
      bridge = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      // A stand-in DirCon bridge: echoes what it gets, prefixed with 0xEE.
      bridge.listen((client) {
        bridgeClients.add(client);
        client.listen((data) => client.add([0xEE, ...data]));
      });
      withBridge = OpenBikeControlBrowserEmulator(
        port: 0,
        bridgeTargets: () => [
          BrowserBridgeTarget(
            id: 'bridge:kickr',
            name: 'KICKR BC',
            services: ['00001826-0000-1000-8000-00805f9b34fb'],
            port: bridge.port,
          ),
        ],
      );
      await withBridge.startServer();
    });

    tearDown(() async {
      for (final client in bridgeClients) {
        client.destroy();
      }
      bridgeClients.clear();
      await withBridge.stopServer();
      await bridge.close();
    });

    Future<(WebSocket, StreamQueue)> open(String query) async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${withBridge.boundPort}?$query',
        headers: {'Origin': 'chrome-extension://abcdef'},
      );
      sockets.add(socket);
      return (socket, StreamQueue(socket));
    }

    test('the hello offers the controller and every running bridge', () async {
      final (_, queue) = await open('probe=1');
      final hello = jsonDecode(await queue.next as String) as Map<String, dynamic>;
      final devices = (hello['devices'] as List).cast<Map<String, dynamic>>();
      expect(devices.map((d) => d['id']), ['obc', 'bridge:kickr']);
      expect(devices.last['kind'], 'dircon');
      expect(devices.last['name'], 'KICKR BC');
      expect(devices.last['services'], ['00001826-0000-1000-8000-00805f9b34fb']);
    });

    test('a bridge connection is piped byte for byte to its DirCon port', () async {
      final (socket, queue) = await open('target=bridge%3Akickr');
      await queue.next; // hello
      socket.add([0x01, 0x01, 0x01, 0x00, 0x00, 0x00]);
      expect(await queue.next, [0xEE, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00]);
      expect(withBridge.isConnected.value, isFalse, reason: 'not the controller page');
    });

    test('the bridge going away closes the page side', () async {
      final (_, queue) = await open('target=bridge%3Akickr');
      await queue.next; // hello
      await IntegrationEnv.waitFor(() => bridgeClients.isNotEmpty, description: 'bridge client');
      bridgeClients.single.destroy();
      expect(await queue.hasNext, isFalse);
    });

    test('stopping the server closes an open bridge connection', () async {
      final (socket, queue) = await open('target=bridge%3Akickr');
      await queue.next; // hello
      socket.add([0x01]);
      await queue.next; // piped
      await withBridge.stopServer();
      expect(await queue.hasNext, isFalse);
    });

    test('an unknown device is turned away', () async {
      final (socket, queue) = await open('target=bridge%3Anone');
      await queue.next; // hello
      expect(await queue.hasNext, isFalse);
      expect(socket.closeReason, 'No such device');
    });
  });
}

/// Minimal pull-style reader over a stream, enough for these tests.
class StreamQueue {
  StreamQueue(Stream<dynamic> stream) {
    stream.listen(_buffer.add, onDone: () => _done = true);
  }

  final _buffer = <dynamic>[];
  var _done = false;

  Future<dynamic> get next async {
    await _waitForData();
    if (_buffer.isEmpty) throw StateError('stream closed');
    return _buffer.removeAt(0);
  }

  Future<bool> get hasNext async {
    await _waitForData();
    return _buffer.isNotEmpty;
  }

  Future<void> _waitForData() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (_buffer.isEmpty && !_done) {
      if (DateTime.now().isAfter(deadline)) throw TimeoutException('no data');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}
