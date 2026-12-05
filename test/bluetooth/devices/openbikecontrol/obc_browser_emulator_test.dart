// OpenBikeControl for a browser trainer app on this computer (Grimpa): the
// BikeControl browser extension gives the page a virtual "BikeControl"
// Bluetooth device and carries its traffic over a loopback WebSocket.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/protocol_parser.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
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

  test('only browser extensions may connect, not web pages', () async {
    expect(OpenBikeControlBrowserEmulator.isAllowedOrigin('chrome-extension://abc'), isTrue);
    expect(OpenBikeControlBrowserEmulator.isAllowedOrigin('https://evil.example'), isFalse);
    expect(OpenBikeControlBrowserEmulator.isAllowedOrigin(null), isFalse);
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
