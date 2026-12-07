// Support pitfall: the same physical trainer is listed twice — once from the
// BLE scan, once from mDNS/DirCon — and both entries share one trainerKey, so
// one tap's consent auto-connected both. Two live upstream paths then fought
// over resistance. These tests pin the rule that only one path of a twin is
// ever up: auto-connect leaves the sibling alone while the other holds the
// trainer, and a manual connect on the sibling switches paths (disconnect
// first, then connect) instead of doubling up.
import 'dart:async';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/prop.dart' show LogLevel;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

/// No-op local-notifications backend — `Connection._connect`'s connection
/// listener posts through the plugin, whose platform instance only real plugin
/// registration sets. Same scaffolding as connection_broadcast_test.dart.
class _FakeLocalNotificationsPlatform extends FlutterLocalNotificationsPlatform {
  @override
  Future<void> show({required int id, String? title, String? body, String? payload}) async {}

  @override
  Future<void> cancel({required int id}) async {}

  @override
  Future<void> cancelAll() async {}
}

/// A trainer whose upstream connect/disconnect are recorded instead of run:
/// the rule under test is Connection's orchestration — who is started, who is
/// torn down, in which order — not the transport underneath.
class _FakeTrainer extends ProxyDevice {
  _FakeTrainer(super.scanResult, {required this.events, required this.tag, this.unwindsAfterTeardown = true})
    : failsAfter = null;

  _FakeTrainer.wifi(
    super.scanResult, {
    required this.events,
    required this.tag,
    required super.host,
    required super.port,
    this.failsAfter,
  }) : unwindsAfterTeardown = true,
       super.wifi();

  /// When set, a connect stays in flight this long and then fails without the
  /// transport ever reporting a disconnect (a timeout).
  final Duration? failsAfter;

  final List<String> events;
  final String tag;

  /// Whether a connect still in flight when [disconnect] runs fails through
  /// the torn-down transport a moment later (the normal case — startProxy's
  /// finally then clears `isStarting`), or hangs on forever (pathological).
  final bool unwindsAfterTeardown;

  /// Times Connection's connect path reached this device at all — the probe
  /// for "was `_connect` skipped", which has no other observable side effect
  /// on a device whose own `connect()` declines.
  int connectCalls = 0;

  int get startCalls => events.where((e) => e == '$tag.start').length;
  int get disconnectCalls => events.where((e) => e == '$tag.disconnect').length;

  @override
  Future<void> connect() {
    connectCalls++;
    return super.connect();
  }

  @override
  Future<void> startProxy() async {
    events.add('$tag.start');
    final failsAfter = this.failsAfter;
    if (failsAfter != null) {
      isStarting.value = true;
      await Future<void>.delayed(failsAfter);
      isStarting.value = false;
      throw TimeoutException('connect timed out');
    }
    isConnected = true;
  }

  @override
  Future<void> disconnect() async {
    events.add('$tag.disconnect');
    isConnected = false;
    if (isStarting.value && unwindsAfterTeardown) {
      Future<void>.delayed(const Duration(milliseconds: 120)).then((_) => isStarting.value = false);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await AppLocalizations.load(const Locale('en'));
    SharedPreferences.setMockInitialValues({});
    // IAP attribute refresh on a successful connect reaches Supabase.instance;
    // an offline dummy keeps that path from asserting. No session, no network.
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'proxy-twin-connect-test-anon-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  const trainerName = 'KICKR CORE 1EB7';
  late List<String> events;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    core.connection.devices.clear();
    UniversalBle.setInstance(FakeUniversalBlePlatform());
    FlutterLocalNotificationsPlatform.instance = _FakeLocalNotificationsPlatform();
    IAPManager.instance.setProForTesting(enabled: true);
    // The path switch waits (bounded) for a sibling's in-flight connect to
    // unwind — long enough for the fake's 120 ms unwind, short enough that
    // the refused path below does not stall the suite.
    core.connection.twinReleaseTimeout = const Duration(milliseconds: 400);
    events = [];
    // One tap's consent — stored under the shared key, so it covers both
    // entries of the twin. That is exactly how both used to auto-connect.
    await core.settings.setAutoConnect(trainerName, true);
  });

  tearDown(() async {
    core.connection.devices.clear();
    core.connection.twinReleaseTimeout = const Duration(seconds: 5);
    await core.connection.stop();
  });

  BleDevice scan(String id, {String name = trainerName}) =>
      BleDevice(deviceId: id, name: name, services: const [FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID]);

  _FakeTrainer bleTrainer({String name = trainerName}) =>
      _FakeTrainer(scan('AA:BB:CC:DD:EE:FF', name: name), events: events, tag: 'ble');

  _FakeTrainer wifiTrainer({String name = trainerName, String tag = 'wifi', Duration? failsAfter}) => _FakeTrainer.wifi(
    scan('dircon://$name', name: name),
    events: events,
    tag: tag,
    host: '192.168.1.20',
    port: 36866,
    failsAfter: failsAfter,
  );

  /// Lets the fire-and-forget connect queue behind [Connection.addDevices] run.
  Future<void> drainQueue() => Future<void>.delayed(const Duration(milliseconds: 50));

  group('twin detection', () {
    test('the same trainer over the other transport is the twin', () {
      final ble = bleTrainer();
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);

      expect(core.connection.twinOf(ble), same(wifi));
      expect(core.connection.twinOf(wifi), same(ble));
    });

    test('a different trainer, or the same transport twice, is not a twin', () {
      final ble = bleTrainer();
      final other = wifiTrainer(name: 'TACX NEO 9999');
      core.connection.devices.addAll([ble, other]);
      expect(core.connection.twinOf(ble), isNull);
      expect(core.connection.twinOf(other), isNull);

      // Two Bluetooth entries with one name are two trainers, not one path pair.
      final secondBle = _FakeTrainer(scan('11:22:33:44:55:66'), events: events, tag: 'ble2');
      core.connection.devices.add(secondBle);
      expect(core.connection.twinOf(ble), isNull);
    });

    // Elite trainers advertise the bare model over Bluetooth but brand,
    // model, serial and a trailing "W" over DirCon — the names seen in the
    // field. Matched on the raw name, the twin went unnoticed and both paths
    // came up at once.
    for (final (bleName, wifiName) in const [
      ('RIVO', 'ELITE RIVO 00016 W'),
      ('AVANTI', 'ELITE AVANTI 14193 W'),
      ('JUSTO 2', 'ELITE JUSTO 2 01090 W'),
      ('JUSTO 2', 'ELITE-JUSTO 2-01090-W'),
    ]) {
      test('Elite "$bleName" over Bluetooth is the twin of "$wifiName" over WiFi', () {
        final ble = bleTrainer(name: bleName);
        final wifi = wifiTrainer(name: wifiName);
        core.connection.devices.addAll([ble, wifi]);

        expect(core.connection.twinOf(ble), same(wifi));
        expect(core.connection.twinOf(wifi), same(ble));
      });
    }

    test('a different Elite model is not the twin', () {
      final ble = bleTrainer(name: 'AVANTI');
      final wifi = wifiTrainer(name: 'ELITE RIVO 00016 W');
      core.connection.devices.addAll([ble, wifi]);

      expect(core.connection.twinOf(ble), isNull);
      expect(core.connection.twinOf(wifi), isNull);
    });
  });

  group('auto-connect', () {
    test('leaves the WiFi entry alone while the Bluetooth entry holds the trainer', () async {
      final ble = bleTrainer()..isConnected = true;
      final wifi = wifiTrainer();
      core.connection.devices.add(ble);

      // Discovery queues the WiFi twin for auto-connect, consent and all.
      expect(wifi.shouldAutoConnect, isFalse, reason: 'the sibling holds the trainer');
      core.connection.addDevices([wifi]);
      await drainQueue();

      expect(wifi.startCalls, 0);
      expect(wifi.isConnected, isFalse);
      expect(ble.isConnected, isTrue);
    });

    test('an Elite trainer held over Bluetooth keeps its WiFi entry from auto-connecting', () async {
      // Each name carries its own consent — the rider tapped both entries at
      // some point — so only the twin rule stands between them.
      await core.settings.setAutoConnect('RIVO', true);
      await core.settings.setAutoConnect('ELITE RIVO 00016 W', true);
      final ble = bleTrainer(name: 'RIVO')..isConnected = true;
      final wifi = wifiTrainer(name: 'ELITE RIVO 00016 W');
      core.connection.devices.add(ble);

      expect(wifi.shouldAutoConnect, isFalse, reason: 'the Bluetooth entry holds the trainer');
      core.connection.addDevices([wifi]);
      await drainQueue();

      expect(wifi.startCalls, 0);
      expect(ble.isConnected, isTrue);
    });

    test('a connect still in flight on the sibling counts as holding the trainer', () async {
      final ble = bleTrainer()..isStarting.value = true;
      final wifi = wifiTrainer();
      core.connection.devices.add(ble);

      expect(wifi.shouldAutoConnect, isFalse);
    });

    test('an idle sibling does not block: consent alone auto-connects', () async {
      final ble = bleTrainer();
      final wifi = wifiTrainer();
      core.connection.devices.add(ble);

      expect(wifi.shouldAutoConnect, isTrue);
      core.connection.addDevices([wifi]);
      await drainQueue();

      expect(wifi.startCalls, 1);
    });

    test('a different trainer does not auto-connect while another trainer holds the bridge', () async {
      // The bridge serves one trainer: an idle second one came up beside the
      // ridden one and fed its 0 W telemetry to the trainer app.
      final ble = bleTrainer()..isConnected = true;
      final other = wifiTrainer(name: 'TACX NEO 9999', tag: 'other');
      await core.settings.setAutoConnect('TACX NEO 9999', true);
      core.connection.devices.add(ble);

      expect(other.otherTrainerHoldsBridge, isTrue);
      core.connection.addDevices([other]);
      await drainQueue();

      expect(other.startCalls, 0);
      expect(ble.isConnected, isTrue);
    });

    test('a different trainer picked by hand still connects', () async {
      final ble = bleTrainer()..isConnected = true;
      final other = wifiTrainer(name: 'TACX NEO 9999', tag: 'other');
      await core.settings.setAutoConnect('TACX NEO 9999', true);
      core.connection.devices.addAll([ble, other]);

      await core.connection.connectDevice(other);

      expect(other.startCalls, 1);
    });
  });

  group('manual connect (path switch)', () {
    test('connecting the WiFi entry disconnects the Bluetooth entry first, then starts', () async {
      final ble = bleTrainer()..isConnected = true;
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);

      await core.connection.connectDevice(wifi);

      expect(events, ['ble.disconnect', 'wifi.start']);
      expect(ble.isConnected, isFalse);
      expect(wifi.isConnected, isTrue);
      // The released entry stays listed — it is the way back to the other path.
      expect(core.connection.devices, containsAll([ble, wifi]));
    });

    test('the released sibling is not auto-reconnected while the twin holds the trainer', () async {
      final ble = bleTrainer()..isConnected = true;
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);
      await core.connection.connectDevice(wifi);
      events.clear();

      expect(ble.shouldAutoConnect, isFalse);
      // A rediscovery that re-queues the released entry must not bring it back.
      core.connection.devices.remove(ble);
      core.connection.addDevices([ble]);
      await drainQueue();

      expect(ble.startCalls, 0);
      expect(wifi.isConnected, isTrue);
    });

    test('a sibling still connecting is torn down, and the switch waits for it to unwind', () async {
      final ble = bleTrainer()..isStarting.value = true;
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);

      await core.connection.connectDevice(wifi);

      expect(events, ['ble.disconnect', 'wifi.start']);
      expect(ble.isStarting.value, isFalse);
      expect(wifi.isConnected, isTrue);
    });

    test('a sibling that never unwinds: the switch is refused, out loud, before this entry connects', () async {
      final ble = _FakeTrainer(scan('AA:BB:CC:DD:EE:FF'), events: events, tag: 'ble', unwindsAfterTeardown: false)
        ..isStarting.value = true;
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);
      final alerts = <AlertNotification>[];
      final sub = core.connection.actionStream.listen((n) {
        if (n is AlertNotification) alerts.add(n);
      });
      addTearDown(sub.cancel);

      await core.connection.connectDevice(wifi);
      // The action stream is a plain broadcast stream: it hands the alert to
      // its listeners a turn later.
      await pumpEventQueue();

      // Torn down, but still "connecting" past the bound: refused, not
      // doubled up — and refused by connectDevice itself, before the connect
      // path ever reaches this entry (its own auto-connect gate is not what
      // a manual connect may rely on).
      expect(events, ['ble.disconnect']);
      expect(wifi.connectCalls, 0);
      expect(wifi.isConnected, isFalse);
      // The rider is told, not left staring at a radio that snapped back.
      expect(alerts, hasLength(1));
      expect(alerts.single.level, LogLevel.LOGLEVEL_WARNING);
      expect(alerts.single.alertMessage, contains(trainerName));
      // Consent stays: it is the one shared key under which the sibling is
      // still holding the trainer. Clearing it would strip that one too.
      expect(core.settings.getAutoConnect(trainerName), isTrue);
    });

    test('switching back is symmetric', () async {
      final ble = bleTrainer();
      final wifi = wifiTrainer()..isConnected = true;
      core.connection.devices.addAll([ble, wifi]);

      await core.connection.connectDevice(ble);

      expect(events, ['wifi.disconnect', 'ble.start']);
    });

    test('a connect on a trainer whose twin is idle touches nothing else', () async {
      final ble = bleTrainer();
      final wifi = wifiTrainer();
      core.connection.devices.addAll([ble, wifi]);

      await core.connection.connectDevice(wifi);

      expect(events, ['wifi.start']);
      expect(ble.disconnectCalls, 0);
    });

    test('a different trainer is left connected', () async {
      final ble = bleTrainer()..isConnected = true;
      final other = wifiTrainer(name: 'TACX NEO 9999', tag: 'other');
      await core.settings.setAutoConnect('TACX NEO 9999', true);
      core.connection.devices.addAll([ble, other]);

      await core.connection.connectDevice(other);

      expect(events, ['other.start']);
      expect(ble.isConnected, isTrue);
    });
  });

  // Support chat 62e9c937: FitSwitch advertises over WiFi and Bluetooth, the
  // rider bridges the WiFi one. On every launch the Bluetooth scan finds the
  // trainer long before mDNS does, so no twin held it yet and the shared
  // consent auto-connected the Bluetooth entry, which then failed over and
  // over (Windows "Catastrophic failure"). The path the rider uses is
  // remembered, and only that entry auto-connects.
  group('remembered path across launches', () {
    /// A fresh launch: nothing listed, nothing connected, prefs kept.
    void relaunch() {
      core.connection.devices.clear();
      events.clear();
    }

    test('the Bluetooth entry found first does not auto-connect when the rider bridges over WiFi', () async {
      final wifi = wifiTrainer();
      core.connection.devices.add(wifi);
      await core.connection.connectDevice(wifi);
      expect(wifi.startCalls, 1);

      relaunch();
      final ble = bleTrainer();
      expect(ble.shouldAutoConnect, isFalse, reason: 'the rider uses the WiFi path');
      core.connection.addDevices([ble]);
      await drainQueue();
      expect(ble.startCalls, 0);

      // The WiFi entry turns up later and comes up as usual.
      final wifiAgain = wifiTrainer();
      core.connection.addDevices([wifiAgain]);
      await drainQueue();
      expect(wifiAgain.startCalls, 1);
    });

    test('the remembered WiFi path never turns up: the Bluetooth entry comes up in its place', () async {
      core.connection.rememberedPathTimeout = const Duration(milliseconds: 100);
      addTearDown(() => core.connection.rememberedPathTimeout = const Duration(seconds: 20));
      final wifi = wifiTrainer();
      core.connection.devices.add(wifi);
      await core.connection.connectDevice(wifi);

      relaunch();
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      await drainQueue();
      expect(ble.startCalls, 0, reason: 'the WiFi path still has its time to turn up');

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(ble.startCalls, 1, reason: 'the trainer is not left disconnected');
      expect(core.settings.getTrainerUpstream(trainerName), 'wifi', reason: 'the next launch tries WiFi first again');
    });

    test('the remembered WiFi path turns up in time: the Bluetooth entry stays put', () async {
      core.connection.rememberedPathTimeout = const Duration(milliseconds: 100);
      addTearDown(() => core.connection.rememberedPathTimeout = const Duration(seconds: 20));
      final wifi = wifiTrainer();
      core.connection.devices.add(wifi);
      await core.connection.connectDevice(wifi);

      relaunch();
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      await drainQueue();
      final wifiAgain = wifiTrainer();
      core.connection.addDevices([wifiAgain]);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(wifiAgain.startCalls, 1);
      expect(ble.startCalls, 0);
    });

    /// The rider bridged over WiFi on an earlier launch; this launch waits
    /// [timeout] for that path.
    Future<void> rememberWifi(Duration timeout) async {
      core.connection.rememberedPathTimeout = timeout;
      addTearDown(() => core.connection.rememberedPathTimeout = const Duration(seconds: 20));
      final wifi = wifiTrainer();
      core.connection.devices.add(wifi);
      await core.connection.connectDevice(wifi);
      relaunch();
    }

    test('the remembered WiFi path is still connecting when its time is up, then fails: Bluetooth comes up', () async {
      await rememberWifi(const Duration(milliseconds: 100));
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      await drainQueue();
      // Found late, and its connect is still in flight when the wait ends.
      final wifiAgain = wifiTrainer(failsAfter: const Duration(milliseconds: 150));
      core.connection.addDevices([wifiAgain]);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(wifiAgain.isStarting.value, isTrue);
      expect(ble.startCalls, 0, reason: 'never both at once');

      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(wifiAgain.isConnectedOrConnecting, isFalse);
      expect(ble.startCalls, 1, reason: 'the failed WiFi path must not leave the trainer disconnected');
    });

    test('the remembered WiFi path is listed but never connects: Bluetooth comes up after the last wait', () async {
      await rememberWifi(const Duration(milliseconds: 100));
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      // Listed and idle, and not given up either: nothing is trying it.
      final wifiAgain = wifiTrainer();
      core.connection.devices.add(wifiAgain);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(ble.startCalls, 0, reason: 'a listed path gets more than one wait');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(ble.startCalls, 1);
      expect(wifiAgain.startCalls, 0);
    });

    test('the remembered WiFi path connects, then drops for good mid-ride: Bluetooth comes up', () async {
      await rememberWifi(const Duration(milliseconds: 100));
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      await drainQueue();
      final wifiAgain = wifiTrainer();
      core.connection.addDevices([wifiAgain]);

      // Well past the first wait: a connected remembered path keeps the trainer.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(wifiAgain.isConnected, isTrue);
      expect(ble.startCalls, 0, reason: 'a connected twin wins');

      // The WiFi link goes away and is not found again.
      wifiAgain.isConnected = false;
      await core.connection.disconnect(wifiAgain, forget: false, persistForget: false, dropped: true);
      expect(core.connection.devices, isNot(contains(wifiAgain)));
      expect(ble.startCalls, 0, reason: 'the dropped path gets its time to come back first');

      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(ble.startCalls, 1);
    });

    test('the remembered WiFi path drops mid-ride and comes back in time: Bluetooth stays put', () async {
      await rememberWifi(const Duration(milliseconds: 100));
      final ble = bleTrainer();
      core.connection.addDevices([ble]);
      await drainQueue();
      final wifiAgain = wifiTrainer();
      core.connection.addDevices([wifiAgain]);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      wifiAgain.isConnected = false;
      await core.connection.disconnect(wifiAgain, forget: false, persistForget: false, dropped: true);
      final wifiBack = wifiTrainer(tag: 'wifiBack');
      core.connection.addDevices([wifiBack]);
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(wifiBack.isConnected, isTrue);
      expect(ble.startCalls, 0);
    });

    test('picking the Bluetooth entry by hand makes it the remembered path', () async {
      final wifi = wifiTrainer();
      core.connection.devices.add(wifi);
      await core.connection.connectDevice(wifi);

      final ble = bleTrainer();
      core.connection.devices.add(ble);
      await core.connection.connectDevice(ble);
      expect(ble.startCalls, 1, reason: 'a manual pick always connects');

      relaunch();
      final wifiAgain = wifiTrainer();
      expect(wifiAgain.shouldAutoConnect, isFalse);
      final bleAgain = bleTrainer();
      expect(bleAgain.shouldAutoConnect, isTrue);
    });

    test('consent from before the path was remembered: the path that comes up is remembered', () async {
      final wifi = wifiTrainer();
      core.connection.addDevices([wifi]);
      await drainQueue();
      expect(wifi.startCalls, 1);

      relaunch();
      expect(bleTrainer().shouldAutoConnect, isFalse);
      expect(wifiTrainer().shouldAutoConnect, isTrue);
    });
  });
}
