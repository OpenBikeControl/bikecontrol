import 'dart:async';
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/models/shifting_config.dart';
import 'package:bike_control/services/overlay/overlay_state.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/widgets/home/virtual_shifting_card.dart';
import 'package:bike_control/widgets/menu.dart';
import 'package:bike_control/widgets/overlay/trainer_overlay_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:prop/transports/trainer_transport.dart';
import 'package:prop/utils/thinkrider_frame.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

/// Records the trainer-side writes; answers nothing on its own.
class _Transport extends TrainerTransport {
  final writes = <List<int>>[];
  final subscribed = <String>[];

  @override
  String get id => 'think';
  @override
  Future<void> connect() async {}
  @override
  Future<List<BleService>> discoverServices() async => const [];
  @override
  Future<Uint8List> read(String service, String characteristic) async => Uint8List(0);
  @override
  Future<void> write(String service, String characteristic, Uint8List bytes, {bool withoutResponse = false}) async =>
      writes.add(bytes);
  @override
  Future<void> subscribe(String service, String characteristic, {required bool indicate}) async =>
      subscribed.add(characteristic.toLowerCase());
  @override
  Stream<({String characteristic, Uint8List value})> get notifications => const Stream.empty();
  @override
  Future<void> disconnect() async {}
}

List<int> reply(int cmd, List<int> payload) {
  final frame = [0xD9, payload.length + 4, cmd, ...payload, 0];
  frame[frame.length - 1] = frame.take(frame.length - 1).fold<int>(0, (a, b) => a + b) & 0xFF;
  return frame;
}

/// A Think XX02 the way the support bundles list it: FTMS plus the vendor fd00.
List<BleService> thinkServices() => [
  BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [
    BleCharacteristic(FitnessBikeDefinition.FITNESS_MACHINE_CONTROL_POINT_UUID, [
      CharacteristicProperty.write,
      CharacteristicProperty.indicate,
    ], []),
  ]),
  BleService(thinkRiderServiceUuid, [
    BleCharacteristic(thinkRiderNotifyUuid, [CharacteristicProperty.notify], []),
    BleCharacteristic(thinkRiderWriteUuid, [CharacteristicProperty.write], []),
  ]),
];

Future<void> main() async {
  await AppLocalizations.load(const Locale('en'));

  late ProxyDevice device;
  late FitnessBikeDefinition def;
  late _Transport transport;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    await core.shiftingConfigs.init();
    core.actionHandler = StubActions();
    transport = _Transport();
    device = ProxyDevice(BleDevice(deviceId: 'think', name: 'Think XX02-1023492'))..services = thinkServices();
    def = FitnessBikeDefinition(
      connectedDevice: device.scanResult,
      connectedDeviceServices: device.services!,
      data: ValueNotifier<String>(''),
      transport: transport,
    );
    device.emulator.debugSetActiveDefinition(def);
    device.debugAttachFitnessBike(def);
  });

  tearDown(() {
    device.debugAttachFitnessBike(null);
    def.dispose();
  });

  void notify(List<int> frame) => def.onNotification(thinkRiderNotifyUuid, Uint8List.fromList(frame));

  Future<void> useTrainerGears(bool on) => core.shiftingConfigs.upsert(
    ShiftingConfig.defaults(trainerKey: device.trainerKey).copyWith(useTrainerGears: on),
  );

  group('wiring', () {
    test('the trainer gear is read for every rider; riding it is the setting', () async {
      await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
      device.debugWireGears(def);
      expect(def.readTrainerOwnGear!(), isTrue);
      def.subscribeToTrainer();
      await pumpEventQueue();
      expect(transport.subscribed, contains(thinkRiderNotifyUuid));
      expect(transport.writes.map((w) => w[2]), contains(ThinkRiderCmd.gear));
      expect(device.offersTrainerGears, isTrue);
      expect(device.usesTrainerGears, isFalse);
      expect(def.trainerGearsInEffect.value, isFalse);

      await useTrainerGears(true);
      expect(device.trainerGearsSetting, isTrue);
      expect(device.usesTrainerGears, isFalse, reason: 'not before the trainer reported a gear');
      expect(def.trainerGearsInEffect.value, isFalse);

      notify(reply(0x17, [8, 3]));
      expect(device.usesTrainerGears, isTrue);
      expect(def.trainerGearsInEffect.value, isTrue);

      await useTrainerGears(false);
      expect(def.trainerGearsInEffect.value, isFalse);
    });

    test('ShiftingConfig.useTrainerGears is unset by default and round-trips through JSON', () {
      final cfg = ShiftingConfig.defaults(trainerKey: 'k');
      expect(cfg.useTrainerGears, isNull, reason: 'unset until the rider chooses');
      final on = cfg.copyWith(useTrainerGears: true);
      expect(ShiftingConfig.fromJson(on.toJson()).useTrainerGears, isTrue);
      expect(on == cfg, isFalse);
    });

    test('a shifter connected to the trainer gets one notice per connection', () async {
      await core.shiftingConfigs.upsert(ShiftingConfig.defaults(trainerKey: device.trainerKey));
      final notices = <String>[];
      final sub = core.connection.actionStream.listen((n) {
        if (n is AlertNotification) notices.add(n.alertMessage);
      });
      device.debugWireGears(def);
      def.subscribeToTrainer();
      await pumpEventQueue();
      final name = 'THINK VS01'.codeUnits;
      notify(reply(0x19, [1, 0, 0, 0, 7, name.length, ...name]));
      notify(reply(0x19, [0, 0, 0, 0, 7, name.length, ...name]));
      notify(reply(0x19, [1, 0, 0, 0, 7, name.length, ...name]));
      await pumpEventQueue();
      expect(notices.where((n) => n.contains('THINK VS01')), hasLength(1));
      expect(notices.single, contains("Use the trainer's gears"));
      await sub.cancel();
    });
  });

  group('support bundle', () {
    test('ownGear=off while the trainer has the service but nothing reads it', () {
      def.readTrainerOwnGear = () => false;
      def.subscribeToTrainer();
      expect(describeProxyDevice(device), contains('ownGear=off'));
    });

    test('ownGear carries the gear, the trainer shifter and the frame counts', () async {
      def.readTrainerOwnGear = () => true;
      def.subscribeToTrainer();
      await pumpEventQueue();
      final name = 'THINK VS01'.codeUnits;
      notify(reply(0x19, [1, 0, 0, 0, 7, name.length, ...name]));
      notify(reply(0x17, [8, 3]));
      final line = describeProxyDevice(device);
      expect(line, contains('ownGear=gear:3·int:8%·shifter:THINK VS01(connected)'));
    });

    test('no ownGear field on a trainer without the service', () {
      final other = ProxyDevice(BleDevice(deviceId: 'k', name: 'KICKR CORE'))
        ..services = [BleService(FitnessBikeDefinition.FITNESS_MACHINE_SERVICE_UUID, [])];
      other.debugAttachFitnessBike(
        FitnessBikeDefinition(
          connectedDevice: other.scanResult,
          connectedDeviceServices: other.services!,
          data: ValueNotifier<String>(''),
        ),
      );
      expect(describeProxyDevice(other), isNot(contains('ownGear')));
      other.debugAttachFitnessBike(null);
    });
  });

  group('overlay', () {
    test('trainerGearLabel only while the trainer\'s own gears are in effect', () async {
      var own = false;
      def.readTrainerOwnGear = () => true;
      def.useTrainerOwnGears = () => own;
      def.subscribeToTrainer();
      await pumpEventQueue();
      notify(reply(0x17, [8, 4]));
      expect(trainerGearLabel(def), isNull, reason: 'BikeControl shifts');
      own = true;
      def.syncTrainerOwnGear();
      expect(trainerGearLabel(def), '+4');
    });

    test('the state carries the trainer gear across the isolate boundary', () {
      const s = TrainerOverlayState(
        gear: 12,
        maxGear: 24,
        gearRatio: 2.4,
        mode: TrainerMode.simMode,
        powerW: 200,
        cadenceRpm: 90,
        ergTargetW: null,
        fields: {},
        trainerGear: '-2',
      );
      final back = TrainerOverlayState.fromJson(s.toJson());
      expect(back.trainerGear, '-2');
      expect(back, s);
      expect(s == TrainerOverlayState.fromJson({...s.toJson()}..remove('trainerGear')), isFalse);
    });

    testWidgets('the overlay shows the trainer gear in place of BikeControl\'s', (tester) async {
      await tester.pumpWidget(
        ShadcnApp(
          localizationsDelegates: const [...ShadcnLocalizations.localizationsDelegates, AppLocalizations.delegate],
          supportedLocales: const [Locale('en')],
          home: Center(
            child: TrainerOverlayView(
              state: ValueNotifier(
                const TrainerOverlayState(
                  gear: 12,
                  maxGear: 24,
                  gearRatio: 2.4,
                  mode: TrainerMode.simMode,
                  powerW: 200,
                  cadenceRpm: 90,
                  ergTargetW: null,
                  fields: {},
                  trainerGear: '+3',
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('+3'), findsOneWidget);
      expect(find.text('TRAINER GEAR'), findsOneWidget);
      expect(find.text('12'), findsNothing);
    });

    testWidgets('the overlay has no − / + for a trainer that shifts by itself, except in ERG', (tester) async {
      Future<void> pump(TrainerMode mode) => tester.pumpWidget(
        ShadcnApp(
          localizationsDelegates: const [...ShadcnLocalizations.localizationsDelegates, AppLocalizations.delegate],
          supportedLocales: const [Locale('en')],
          home: Center(
            child: TrainerOverlayView(
              state: ValueNotifier(
                TrainerOverlayState(
                  gear: 12,
                  maxGear: 24,
                  gearRatio: 2.4,
                  mode: mode,
                  powerW: 200,
                  cadenceRpm: 90,
                  ergTargetW: mode == TrainerMode.ergMode ? 200 : null,
                  fields: const {OverlayField.controls},
                  trainerGear: '+3',
                ),
              ),
            ),
          ),
        ),
      );

      await pump(TrainerMode.simMode);
      expect(find.byIcon(LucideIcons.plus), findsNothing);

      await pump(TrainerMode.ergMode);
      expect(find.byIcon(LucideIcons.plus), findsOneWidget, reason: 'the target watts still need them');
      expect(find.byIcon(LucideIcons.minus), findsOneWidget);
    });
  });

  testWidgets('the home card shows the trainer gear while its own gears are in effect', (tester) async {
    def.readTrainerOwnGear = () => true;
    def.useTrainerOwnGears = () => true;
    def.subscribeToTrainer();
    await tester.pump();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        localizationsDelegates: const [...ShadcnLocalizations.localizationsDelegates, AppLocalizations.delegate],
        supportedLocales: const [Locale('en')],
        home: Scaffold(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: VirtualShiftingCard(definition: def, trainerName: 'Think XX02'),
          ),
        ),
      ),
    );
    expect(find.text('Trainer gear'), findsNothing, reason: 'no gear reported yet');
    notify(reply(0x17, [12, 0xFF]));
    await tester.pump();
    expect(find.text('-1'), findsOneWidget);
    expect(find.text('Trainer gear'), findsOneWidget);
    // Let the FTMS control-grant wait the plain-grade write started run out.
    await tester.pump(const Duration(seconds: 2));
    def.dispose();
    await tester.pump();
  });
}
