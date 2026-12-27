import 'dart:ui' as ui;

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/cycplus/cycplus_bc2.dart';
import 'package:bike_control/bluetooth/devices/cycplus/cycplus_t7h.dart';
import 'package:bike_control/bluetooth/devices/elite/elite_square.dart';
import 'package:bike_control/bluetooth/devices/hid/hid_device.dart';
import 'package:bike_control/bluetooth/devices/magene/onelap_key.dart';
import 'package:bike_control/bluetooth/devices/muov/muov_bike.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart';
import 'package:bike_control/bluetooth/devices/shimano/shimano_di2.dart';
import 'package:bike_control/bluetooth/devices/sram/sram_axs.dart';
import 'package:bike_control/bluetooth/devices/stages/stages_smart_bike.dart';
import 'package:bike_control/bluetooth/devices/tacx/tacx_neo_bike.dart';
import 'package:bike_control/bluetooth/devices/thinkrider/thinkrider_vs200.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_pro.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart';
import 'package:bike_control/bluetooth/devices/wheeltop/wheeltop_eds.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_click.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play_fw2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/emulation/emulated_ble_platform.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/pages/controller_settings.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/zwift.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/controller/controller_3d_ink.dart';
import 'package:bike_control/widgets/controller/controller_assignment_card.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_3d_viewport.dart';
import 'package:bike_control/widgets/keymap/cockpit_3d_mapping.dart';
import 'package:bike_control/widgets/status_icon.dart';
import 'package:bike_control/widgets/unlock_toggle.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'package:prop/prop.dart' show ShimanoShifterSwitches, ShimanoSwitchFunction;
import 'package:prop/utils/prefs.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    UniversalBle.setInstance(FakeUniversalBlePlatform());
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'cockpit-3d-test-anon-key', // ignore: deprecated_member_use
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    propPrefs.initialize(await SharedPreferences.getInstance());
    core.actionHandler = StubActions();
    final app = Zwift();
    core.settings.setTrainerApp(app);
    core.settings.setKeyMap(app);
    core.actionHandler.init(app);
  });

  test('Zwift Ride 3D mesh contains all 20 button anchors', () async {
    final model = await Controller3DModel.load(Controller3DRegistry.zwiftRideMeshAsset);
    expect(model.parts, hasLength(83));
    expect(model.parts.fold<int>(0, (total, part) => total + part.triangleCount), 22568);
    for (final part in model.parts) {
      expect(part.normals.length, part.vertices.length);
      expect(part.indices.length % 3, 0);
      expect(part.normals.every((value) => value.abs() <= 1), isTrue);
    }
    expect(model.buttons.length, 20);
    expect(
      model.buttonsById.keys,
      containsAll(['shiftUpLeft', 'shiftDownRight', 'paddleLeftOutward', 'powerUpRight', 'y']),
    );
    // Side buttons orbit sharply to the outer profile (>60 deg yaw)
    expect(model.buttonsById['shiftUpLeft']!.camera.yaw.abs(), greaterThan(60));
    expect(model.buttonsById['shiftUpRight']!.camera.yaw.abs(), greaterThan(60));
  });

  testWidgets('Zwift Ride opens Option D 3D cockpit and zooms on side & drop buttons', (tester) async {
    tester.view.physicalSize = const Size(1120, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ride = ZwiftRide(BleDevice(deviceId: 'zwift-ride-3d', name: 'Zwift Ride'))
      ..firmwareVersion = '1.2.0'
      ..isConnected = true
      ..batteryLevel = 86;

    await tester.runAsync(() => Controller3DRegistry.loadFor(ride));
    await tester.pumpWidget(
      ShadcnApp(
        debugShowCheckedModeBanner: false,
        theme: BkTheme.build(Brightness.dark),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: BkComponentThemes(child: ControllerSettingsPage(device: ride)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.byKey(const ValueKey('controller-3d-viewport')), findsOneWidget);
    expect(find.textContaining('not affiliated with or endorsed by Zwift'), findsOneWidget);
    expect(find.byKey(const ValueKey('mapping-detail')), findsOneWidget);
    final header = find.byType(BkPageHeader);
    expect(find.descendant(of: header, matching: find.text('Zwift Ride')), findsOneWidget);
    expect(find.descendant(of: header, matching: find.text('86%')), findsOneWidget);
    expect(find.descendant(of: header, matching: find.text('1.2.0')), findsOneWidget);

    final list = find.byKey(const ValueKey('mapping-list'));
    expect(find.ancestor(of: list, matching: find.byType(SingleChildScrollView)), findsOneWidget);
    expect(tester.getSize(list).height, greaterThan(540));
    expect(
      tester.getRect(find.text(AppLocalizations.current.resetToDefaults)).top,
      greaterThan(tester.getRect(list).bottom),
    );

    // Tap a side shift button to trigger animated 3D camera orbit & zoom
    final sideRow = find.byKey(const ValueKey('mapping-row-shiftUpLeft'));
    await tester.ensureVisible(sideRow);
    await tester.tap(sideRow);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('mapping-detail-shiftUpLeft')), findsOneWidget);

    final keymap = core.actionHandler.supportedApp!.keymap;
    keymap.reset();
    await tester.pumpAndSettle();
    final filter = find.text('Unassigned (20)');
    await tester.ensureVisible(filter);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.ensureVisible(sideRow);
    await tester.tap(sideRow);
    await tester.pumpAndSettle();
    keymap.getOrCreateKeyPair(ZwiftButtons.y, trigger: ButtonTrigger.doubleClick).inGameAction = InGameAction.uturn;
    await tester.pumpAndSettle();
    expect(find.text('Unassigned (19)'), findsOneWidget);
    expect(find.byKey(const ValueKey('mapping-row-y')), findsNothing);
    expect(sideRow, findsOneWidget);
    await tester.ensureVisible(find.text('All (20)'));
    await tester.tap(find.text('All (20)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mapping-row-y')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a controller can be renamed, and gets its own name back when cleared', (tester) async {
    tester.view.physicalSize = const Size(500, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    ZwiftClickV2RightSide device(String id) => ZwiftClickV2RightSide(BleDevice(deviceId: id, name: 'Zwift Click'))
      ..claimButtons()
      ..isConnected = true;
    final other = device('first-puck');
    final puck = device('rename-me');
    core.connection.devices.addAll([other, puck]);
    addTearDown(core.connection.devices.clear);
    await tester.runAsync(() => Controller3DRegistry.loadFor(puck));
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.dark),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: BkComponentThemes(child: ControllerSettingsPage(device: puck)),
      ),
    );
    await tester.pumpAndSettle();
    final header = find.byType(BkPageHeader);

    Future<void> rename(String name) async {
      await tester.ensureVisible(find.byKey(const ValueKey('controller-rename')));
      await tester.tap(find.byKey(const ValueKey('controller-rename')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text(AppLocalizations.current.ok));
      await tester.pumpAndSettle();
    }

    await rename('ZCV2-A');
    expect(find.descendant(of: header, matching: find.text('ZCV2-A')), findsOneWidget);
    expect(core.settings.getDeviceName('rename-me'), 'ZCV2-A');

    // The page names the controller once, in its header, not on every button.
    expect(find.textContaining('(ZCV2-A)'), findsNothing);

    await rename('');
    expect(find.descendant(of: header, matching: find.text('ZCV2-A')), findsNothing);
    expect(find.descendant(of: header, matching: find.textContaining('Zwift Click V2')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  BleDevice scan() => BleDevice(deviceId: 'guide-test', name: 'Controller');

  test('guides expose exactly the assignable inputs, including split pucks and Play firmware variants', () async {
    final cases = <BaseDevice, String>{
      ZwiftClick(scan()): 'zwift_click_v1',
      ThinkRiderVs200(scan()): 'thinkrider_vs200',
      CycplusBc2(scan()): 'cycplus_bc2',
      ZwiftClickV2(scan()): 'zwift_click_v2',
      ZwiftClickV2LeftSide(scan()): 'zwift_click_v2',
      ZwiftClickV2RightSide(scan()): 'zwift_click_v2',
      ZwiftPlay(scan(), deviceType: ZwiftDeviceType.playLeft): 'zwift_play',
      ZwiftPlay(scan(), deviceType: ZwiftDeviceType.playRight): 'zwift_play',
      ZwiftPlayFw2(scan()): 'zwift_play',
      OnelapKey(scan()): 'onelap',
      EliteSquare(scan()): 'shifters',
      WahooKickrBikeShift(scan()): 'shifters',
      WahooKickrBikePro(scan()): 'zwift_ride',
      MuovBike(scan()): 'zwift_ride',
      CycplusT7h(scan()): 'shifters',
      StagesSmartBike(scan()): 'shifters',
      TacxNeoBike(scan()): 'shifters',
      ShimanoDi2(scan())..availableButtons.addAll(ShimanoDi2Buttons.values): 'di2',
    };
    for (final entry in cases.entries) {
      final device = entry.key;
      final model = await Controller3DRegistry.loadFor(device);
      expect(model.modelName, entry.value, reason: device.runtimeType.toString());
      final names = device.availableButtons.map((b) => b.name).toSet();
      expect(model.buttonsById.keys, unorderedEquals(names));
      for (final anchor in model.buttons) {
        expect((anchor.camera.target - anchor.pos).length, lessThan(.001));
        expect((anchor.camera.eye - anchor.pos).dot(anchor.normal), greaterThan(0));
        expect(
          model.parts.any((p) => p.buttonId == anchor.id.replaceFirst('Outward', 'Inward')),
          isTrue,
          reason: anchor.id,
        );
      }
      if (device is ZwiftPlay || device is ZwiftClickV2LeftSide || device is ZwiftClickV2RightSide) {
        expect(model.hoodCameras, isEmpty);
        final negative = model.buttons.first.side == 'left';
        expect(model.parts.every((p) => (p.vertices.first < 0) == negative), isTrue);
      }
    }
  });

  // The model receives installed button names. The device tests cover
  // decoding these names, which the public Bluetooth stub cannot do.
  SramAxs axs([List<String> extra = const []]) => SramAxs(scan())
    ..availableButtons.addAll([
      for (final side in ['Left', 'Right']) ...[
        ControllerButton('SRAM $side Shifter'),
        for (final role in extra) ControllerButton('SRAM $side – $role'),
      ],
    ]);

  test('road shifters expose only installed controls and keep each target visible', () async {
    for (final device in <BaseDevice>[
      ShimanoDi2(scan())..availableButtons.addAll(ShimanoDi2Buttons.values),
      axs(),
      axs(['Bonus']),
      axs(['Aux Top', 'Aux Bottom']),
    ]) {
      final model = await Controller3DRegistry.loadFor(device);
      expect(model.modelName, device is SramAxs ? 'sram_axs' : 'di2');
      final installed = device.availableButtons.map((b) => b.name);
      expect(model.buttonsById.keys, unorderedEquals(installed));
      expect(model.parts.map((p) => p.buttonId).whereType<String>().toSet(), unorderedEquals(installed));
      for (final a in model.buttons) {
        expect(a.side, a.id.contains('Left') || a.id.contains('Di2 L') ? 'left' : 'right');
        for (final pose in [model.overviewCamera, model.hoodCameras[a.side]!, a.camera]) {
          const size = Size(350, 380);
          final scene = ControllerInkScene.build(
            model: model,
            pose: pose,
            size: size,
            selectedButtonId: a.id,
            isDark: false,
          );
          final (x, y, depth) = scene.frame.project(a.pos.x, a.pos.y, a.pos.z);
          expect((Offset.zero & size).contains(Offset(x, y)), isTrue, reason: a.id);
          expect((pose.eye - a.pos).normalized().dot(a.normal), greaterThan(.08), reason: a.id);
          expect(scene.isVisible(x, y, depth, slack: .03), isTrue, reason: a.id);
        }
      }
    }
  });

  test('only known positions get road shifter meshes', () async {
    final unknown = axs()..availableButtons.add(const ControllerButton('SRAM Wireless Blip 1'));
    expect(Controller3DRegistry.assetFor(unknown), isNull);
    final single = axs()..availableButtons.removeLast();
    final model = await Controller3DRegistry.loadFor(single);
    expect(model.hoodCameras, isEmpty);
    expect(model.parts.every((part) => part.vertices.first < 0), isTrue);

    final di2 = ShimanoDi2(scan());
    for (var i = 1; i <= 4; i++) {
      di2.availableButtons.add(ControllerButton('D-Fly Channel $i'));
    }
    await core.settings.setShimanoDfly('guide-test', true);
    expect(Controller3DRegistry.assetFor(di2), isNull);
    await core.settings.setShimanoSwitchBackup('guide-test', [
      for (final slot in [0, 1])
        ShimanoShifterSwitches(
          slot: slot,
          a: slot == 0 ? ShimanoSwitchFunction.fdUp : ShimanoSwitchFunction.rdUp,
          b: slot == 0 ? ShimanoSwitchFunction.fdDown : ShimanoSwitchFunction.rdDown,
          c: ShimanoSwitchFunction.none,
          s: ShimanoSwitchFunction.none,
        ),
    ]);
    final channels = await Controller3DRegistry.loadFor(di2);
    expect(channels.modelName, 'di2');
    expect(channels.buttons.map((b) => b.short), ['C1', 'C2', 'C3', 'C4']);
  });

  test('controllers with unknown button positions get no numbered keypad', () {
    for (final device in <BaseDevice>[
      OpenBikeControlDevice(scan()),
      WheeltopEds(scan(), edsType: WheeltopEdsType.ox),
    ]) {
      expect(device.availableButtons.length, greaterThan(3), reason: device.runtimeType.toString());
      expect(Controller3DRegistry.assetFor(device), isNull, reason: device.runtimeType.toString());
    }
  });

  test('Bluetooth media remotes get no 3D view, however many buttons they learn', () {
    final remote = HidDevice('Bluetooth Media Remote', uniqueId: HidDevice.mediaRemoteId)
      ..availableButtons.addAll([const ControllerButton('volumeUp'), const ControllerButton('volumeDown')]);
    expect(Controller3DRegistry.assetFor(remote), isNull);
    remote.availableButtons.addAll([const ControllerButton('rewind'), const ControllerButton('rewind')]);
    expect(Controller3DRegistry.assetFor(remote), isNull);
    remote.availableButtons.add(const ControllerButton('fastForward'));
    expect(Controller3DRegistry.assetFor(remote), isNull);
  });

  testWidgets('two-button guides select the full rocker faces in the existing mapping orientation', (tester) async {
    tester.view.physicalSize = const Size(1024, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final device in <BaseDevice>[ZwiftClick(scan()), ThinkRiderVs200(scan()), CycplusBc2(scan())]) {
      final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
      expect(model.hoodCameras, isEmpty);
      final layout = device.controllerLayout!;
      ControllerButton? picked;
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(Brightness.light),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Center(
            child: Controller3DViewport(
              key: ValueKey(model.modelName),
              model: model,
              availableButtons: device.availableButtons,
              keymap: Keymap(keyPairs: []),
              height: 600,
              selectedButton: null,
              onButtonSelected: (_, button) => picked = button,
            ),
          ),
        ),
      );
      final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
      for (final button in device.availableButtons) {
        final anchor = model.buttonsById[button.name]!;
        expect(anchor.short, button.action == InGameAction.shiftUp ? '+' : '−');
        final bounds = tester.getRect(canvas);
        final pos = anchor.pos;
        final frame = ControllerCameraFrame.fromPose(model.overviewCamera, bounds.size);
        final (x, y, _) = frame.project(pos.x, pos.y, pos.z);
        final expected = layout.positions.entries.singleWhere((entry) => entry.key.name == button.name).value;
        if (expected.dx != .5) expect(x < bounds.width / 2, expected.dx < .5);
        if (device is ZwiftClick) expect(y < bounds.height / 2, expected.dy < .5);
        picked = null;
        await tester.tapAt(bounds.topLeft + Offset(x + 34, y));
        await tester.pumpAndSettle();
        expect(picked, button, reason: model.modelName);
        final scene = (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
        expect(scene.buttonAt(model, bounds.size.center(Offset.zero)), button.name);
        await tester.tap(find.text('Overview'));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('Click V2 opens in 3D with editable assignments on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftClickV2(scan())
      ..firmwareVersion = '1.2.0'
      ..isConnected = true;
    await core.settings.setClickV2OnboardingDone(true);
    await tester.runAsync(() => Controller3DRegistry.loadFor(device));
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.dark),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: BkComponentThemes(child: ControllerSettingsPage(device: device)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Classic'), findsNothing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    final viewport = find.byType(Controller3DViewport);
    expect(tester.widget<Controller3DViewport>(viewport).model.buttons, hasLength(10));
    expect(find.text('Left puck (5)'), findsOneWidget);
    expect(find.text('Right puck (5)'), findsOneWidget);
    await tester.ensureVisible(find.text('Left puck (5)'));
    await tester.tap(find.text('Left puck (5)'));
    // Measure after the side filter has finished resizing the list.
    await tester.pumpAndSettle();
    final minus = find.byKey(const ValueKey('mapping-row-shiftUpLeft'));
    await tester.ensureVisible(minus);
    final scroll = Scrollable.of(tester.element(minus)).position;
    final before = scroll.pixels;
    expect(before, greaterThan(0));
    await tester.tap(minus);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(tester.widget<Controller3DViewport>(viewport).selectedButton?.name, 'shiftUpLeft');
    expect(tester.takeException(), isNull);
    expect(tester.getSize(viewport).height, greaterThan(450));
    for (final trigger in ButtonTrigger.values) {
      expect(find.byKey(ValueKey('model-assignment-shiftUpLeft-${trigger.name}')), findsOneWidget);
    }
    expect(scroll.pixels, closeTo(before, 1));
    expect(find.text('Settings'), findsNothing);
    expect(find.text('3D'), findsNothing);
    final reset = find.text(AppLocalizations.current.resetToDefaults);
    expect(tester.getRect(reset).top, greaterThan(tester.getRect(find.byKey(const ValueKey('mapping-list'))).bottom));
    await tester.ensureVisible(reset);
    expect(reset.hitTestable(), findsOneWidget);
  });

  testWidgets('Play filters fly to each pod and highlight only buttons without actions', (tester) async {
    tester.view.physicalSize = const Size(744, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftPlayFw2(BleDevice(deviceId: 'play', name: 'Zwift Play'))..isConnected = true;
    final keymap = core.actionHandler.supportedApp!.keymap;
    keymap.reset();
    for (final button in device.availableButtons) {
      if (button.name == 'navigationLeft' || button.name == 'y') continue;
      keymap.getOrCreateKeyPair(button, trigger: ButtonTrigger.singleClick).inGameAction = InGameAction.shiftUp;
    }
    await tester.runAsync(() => Controller3DRegistry.loadFor(device));
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.light),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: BkComponentThemes(child: ControllerSettingsPage(device: device)),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final viewport = find.byType(Controller3DViewport);
    final model = tester.widget<Controller3DViewport>(viewport).model;
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
    ControllerInkScene scene() => (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
    Future<void> tapFilter(String label, CameraPose expected) async {
      final pill = find.text(label);
      await tester.ensureVisible(pill);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect((scene().frame.eye - expected.eye).length, lessThan(.001), reason: label);
    }

    await tapFilter('Left pod (8)', model.hoodCameras['left']!);
    final row = find.byKey(const ValueKey('mapping-row-navigationLeft'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect((scene().frame.eye - model.hoodCameras['left']!.eye).length, greaterThan(.1));
    await tapFilter('Left pod (8)', model.hoodCameras['left']!);
    await tapFilter('Right pod (8)', model.hoodCameras['right']!);
    expect(tester.widget<Controller3DViewport>(viewport).selectedButton, isNull);
    final badges = find.descendant(of: viewport, matching: find.byType(UnassignedBadge));
    expect(badges, findsNothing);
    await tapFilter('Unassigned (2)', model.overviewCamera);
    expect(badges, findsNWidgets(2));
    final yBadge = find.byKey(const ValueKey('unassigned-y'));
    await tester.ensureVisible(yBadge);
    await tester.tap(yBadge);
    await tester.pumpAndSettle();
    expect(tester.widget<Controller3DViewport>(viewport).selectedButton?.name, 'y');
    await tapFilter('Unassigned (2)', model.overviewCamera);
    expect(tester.widget<Controller3DViewport>(viewport).unassignedIds, {'navigationLeft', 'y'});
    expect(scene().highlightingUnassigned, isTrue);
    expect(scene().focusSeams.getBounds().width, greaterThan(100));
    expect(scene().tintOf(model, 'y'), ZwiftButtons.y.color);
    keymap.getOrCreateKeyPair(ZwiftButtons.y, trigger: ButtonTrigger.doubleClick).inGameAction = InGameAction.uturn;
    keymap.signalUpdate();
    await tester.pumpAndSettle();
    expect(tester.widget<Controller3DViewport>(viewport).unassignedIds, {'navigationLeft'});
    expect(yBadge, findsNothing);
    expect(badges, findsOneWidget);
    expect(scene().focusSeams.getBounds().width, lessThan(100));
    keymap.getOrCreateKeyPair(ZwiftButtons.navigationLeft, trigger: ButtonTrigger.singleClick).inGameAction =
        InGameAction.shiftDown;
    keymap.signalUpdate();
    await tester.pumpAndSettle();
    expect(find.text('Unassigned (0)'), findsOneWidget);
    expect(badges, findsNothing);
    expect(scene().focusSeams.getBounds().isEmpty, isTrue);
    expect(scene().focusOutline.getBounds().isEmpty, isTrue);
    await tapFilter('All (16)', model.overviewCamera);
    expect(scene().highlightingUnassigned, isFalse);

    final header = find.byType(BkPageHeader);
    expect(find.descendant(of: header, matching: find.text('Zwift Play')), findsOneWidget);
    expect(find.descendant(of: header, matching: find.byType(StatusIcon)), findsOneWidget);
    expect(find.text(AppLocalizations.current.controllerSettings), findsNothing);
    expect(find.text('Zwift Play'), findsOneWidget);

    final power = find.byKey(const ValueKey('mapping-row-onOffRight'));
    final trigger = find.byKey(const ValueKey('mapping-trigger-onOffRight-singleClick'));
    await tester.ensureVisible(power);
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(trigger, findsOneWidget);
    await tester.ensureVisible(power);
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(trigger, findsNothing);
    expect(tester.widget<Controller3DViewport>(viewport).selectedButton, isNull);
    await tester.ensureVisible(viewport);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final pos = model.buttonsById['onOffRight']!.pos;
    Offset powerPosition() {
      final (x, y, _) = scene().frame.project(pos.x, pos.y, pos.z);
      return tester.getTopLeft(canvas) + Offset(x, y);
    }

    final target = powerPosition();
    for (final dx in [0.0, 1.0, -1.0]) {
      await mouse.moveTo(target + Offset(dx, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('assignment-card-onOffRight')), findsOneWidget);
      expect(powerPosition(), target);
      expect(tester.widget<Controller3DViewport>(viewport).selectedButton, isNull);
    }
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.byType(ControllerAssignmentCard), findsNothing);

    // In a short viewport the power key occupies the usual card area.
    tester.view.physicalSize = const Size(744, 740);
    await tester.pumpAndSettle();
    await tapFilter('All (16)', model.overviewCamera);
    await tester.ensureVisible(viewport);
    await tester.pumpAndSettle();
    final lowerTarget = powerPosition();
    await mouse.moveTo(lowerTarget);
    await tester.pumpAndSettle();
    expect(powerPosition(), lowerTarget);
    expect(tester.getRect(find.byType(ControllerAssignmentCard)).bottom, lessThan(lowerTarget.dy));
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    core.connection.signalChange(device);
    await tester.pumpAndSettle();
    expect(tester.widget<Controller3DViewport>(viewport).selectedButton, isNull);
    await tester.ensureVisible(power);
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(trigger, findsOneWidget);
  });

  testWidgets('Ride hoods reveal the matching paddle and shifters', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftRide(scan());
    final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    for (final size in [const Size(1000, 540), const Size(358, 540), const Size(358, 217)]) {
      tester.view.physicalSize = size;
      final compact = size.height < 250;
      ControllerButton? picked;
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(Brightness.light),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Controller3DViewport(
            key: ValueKey(size),
            model: model,
            availableButtons: device.availableButtons,
            keymap: Keymap(keyPairs: []),
            height: size.height,
            selectedButton: compact ? null : ZwiftButtons.y,
            onButtonSelected: (_, button) => picked = button,
            onEditTrigger: compact ? null : (_, _) {},
            previewLabel: compact ? (b) => b.name : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);

      ControllerInkScene scene() => (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
      Offset button(String id) {
        final pos = model.buttonsById[id]!.pos;
        final (x, y, _) = scene().frame.project(pos.x, pos.y, pos.z);
        return Offset(x, y);
      }

      for (final side in ['Left', 'Right']) {
        final (x, y, _) = scene().frame.project(side == 'Left' ? -2.0 : 2.0, .46, -1.6);
        final hood = Offset(x, y);
        expect(scene().partAt(model, hood)?.name, 'Hood$side');
        await mouse.moveTo(tester.getTopLeft(canvas) + hood);
        await tester.pumpAndSettle();
        expect(scene().focusOutline.getBounds().contains(hood), isTrue);
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(scene().focusOutline.getBounds().contains(hood), isFalse);
        picked = null;
        await tester.tapAt(tester.getTopLeft(canvas) + hood);
        await tester.pumpAndSettle();
        expect(picked?.name, compact ? null : 'paddle${side}Inward');
        for (final id in ['shiftUp$side', 'shiftDown$side']) {
          expect(scene().buttonAt(model, button(id)), id);
        }
        final power = 'powerUp$side';
        final cap = scene().powerUpCenter(model, power)!;
        expect(scene().buttonAt(model, cap), power);
        // A slightly imprecise tap beside the narrow orange edge still counts.
        await tester.tapAt(tester.getTopLeft(canvas) + cap + Offset(side == 'Left' ? 10 : -10, 0));
        await tester.pumpAndSettle();
        expect(picked?.name, power);
        await tester.tap(find.text('Overview'));
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getTopLeft(canvas) + hood);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getTopLeft(canvas) + button('shiftUp$side'));
        await tester.pumpAndSettle();
        expect(picked?.name, 'shiftUp$side');
        await tester.tap(find.text('Overview'));
        await tester.pumpAndSettle();
      }
      await tester.tapAt(tester.getTopLeft(canvas) + button('y'));
      await tester.pumpAndSettle();
      expect(picked?.name, 'y');
    }
  });

  testWidgets('Play overview selects both directions from each exposed paddle edge', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftPlayFw2(scan());
    final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
    for (final size in [const Size(710, 620), const Size(1024, 600), const Size(358, 170)]) {
      tester.view.physicalSize = size;
      final compact = size.height < 200;
      ControllerButton? picked;
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(Brightness.light),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Controller3DViewport(
            key: ValueKey(size),
            model: model,
            availableButtons: device.availableButtons,
            keymap: Keymap(keyPairs: []),
            height: size.height,
            selectedButton: compact ? null : ZwiftButtons.navigationLeft,
            onButtonSelected: (_, button) => picked = button,
            onEditTrigger: compact ? null : (_, _) {},
            previewLabel: compact ? (b) => b.name : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
      final scene = (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
      final bounds = tester.getRect(canvas);
      // Find the actual orange pixels independently of the projected anchors.
      final edges = <String, List<Offset>>{};
      for (var y = 0.5; y < bounds.height; y++) {
        for (var x = 0.5; x < bounds.width; x++) {
          final point = Offset(x, y);
          final id = scene.buttonAt(model, point);
          if (id != null && id.startsWith('paddle')) (edges[id] ??= []).add(point);
        }
      }
      expect(edges.keys, unorderedEquals(['paddleLeftInward', 'paddleRightInward']));
      for (final entry in edges.entries) {
        final pixels = entry.value..sort((a, b) => a.dx.compareTo(b.dx));
        final left = entry.key == 'paddleLeftInward';
        final housing = pixels[pixels.length ~/ 2] + const Offset(0, 24);
        picked = null;
        await tester.tapAt(bounds.topLeft + housing);
        await tester.pumpAndSettle();
        expect(picked, isNull, reason: 'housing below ${entry.key} at $size');
        for (final inward in [true, false]) {
          final point = pixels[(pixels.length * (left == inward ? .75 : .25)).floor()];
          picked = null;
          await tester.tapAt(bounds.topLeft + point);
          await tester.pumpAndSettle();
          expect(
            picked?.name,
            inward ? entry.key : entry.key.replaceFirst('Inward', 'Outward'),
            reason: '$size $point',
          );
          if (!compact) {
            await tester.tap(find.text('Overview'));
            await tester.pumpAndSettle();
          }
        }
      }
    }
  });

  testWidgets('the editor exposes button actions and scales the pinned card on phones', (tester) async {
    tester.view.physicalSize = const Size(358, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftPlayFw2(scan());
    final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
    for (final scale in [1.5, 2.0]) {
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(Brightness.light),
          locale: const Locale('de'),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(size: const Size(358, 520), textScaler: TextScaler.linear(scale)),
            child: Controller3DViewport(
              model: model,
              availableButtons: device.availableButtons,
              keymap: Keymap(keyPairs: []),
              height: 520,
              selectedButton: ZwiftButtons.navigationLeft,
              onButtonSelected: (_, _) {},
              onEditTrigger: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Übersicht'), findsOneWidget);
      expect(
        find.bySemanticsLabel(AppLocalizations.current.a11yEditButtonMapping(ZwiftButtons.navigationLeft.displayName)),
        findsWidgets,
      );
      for (final trigger in ButtonTrigger.values) {
        expect(
          tester.getSize(find.byKey(ValueKey('model-assignment-navigationLeft-${trigger.name}'))).height,
          greaterThanOrEqualTo(44),
        );
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('focused Play grip fits beside or above the assignment card', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftPlayFw2(scan());
    final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
    for (final size in [const Size(710, 620), const Size(358, 520), const Size(1024, 600)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(Brightness.light),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Controller3DViewport(
            key: ValueKey(size),
            model: model,
            availableButtons: device.availableButtons,
            keymap: Keymap(keyPairs: []),
            height: size.height,
            selectedButton: ZwiftButtons.navigationLeft,
            onButtonSelected: (_, _) {},
            onEditTrigger: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Focus'));
      await tester.pumpAndSettle();
      final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
      final scene = (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
      final bounds = tester.getRect(canvas);
      final card = tester.getRect(find.byType(ControllerAssignmentCard)).shift(-bounds.topLeft);
      final target = Offset(scene.frame.cx, scene.frame.cy);
      expect(scene.buttonAt(model, target), 'navigationLeft');
      final bottom = scene.outline.getBounds().bottom;
      expect(bottom, lessThan(bounds.height - 4));
      if (size.width < 720) {
        expect(target.dy, lessThan(card.top));
        // At tablet width the grip continues below the card's top edge.
        // On a phone the card fills the width, so the grip must clear it.
        expect(bottom, size.width == 710 ? greaterThan(card.top + 50) : lessThan(card.top));
      } else {
        expect(target.dx, greaterThan(card.right));
      }
    }
  });

  testWidgets('Hover previews a control, tap selects it and each assignment edits its own trigger', (tester) async {
    tester.view.physicalSize = const Size(1024, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = ZwiftClickV2(scan());
    final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
    final keymap = Keymap(keyPairs: []);
    final actions = [InGameAction.shiftUp, InGameAction.shiftDown, InGameAction.uturn];
    for (final t in ButtonTrigger.values) {
      keymap.getOrCreateKeyPair(ZwiftButtons.y, trigger: t).inGameAction = actions[t.index];
    }
    final edited = <ButtonTrigger>[];
    ControllerButton picked = ZwiftButtons.a;
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.light),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: Center(
          child: StatefulBuilder(
            builder: (context, update) => Controller3DViewport(
              model: model,
              availableButtons: device.availableButtons,
              keymap: keymap,
              height: 480,
              selectedButton: picked,
              onButtonSelected: (_, button) => update(() => picked = button),
              onEditTrigger: (button, trigger) {
                expect(button.name, 'y');
                edited.add(trigger);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
    final bounds = tester.getRect(canvas);
    final pos = model.buttonsById['y']!.pos;
    final frame = (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene.frame;
    final (x, y, _) = frame.project(pos.x, pos.y, pos.z);
    final target = bounds.topLeft + Offset(x, y);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(target);
    await tester.pump();
    expect(find.byKey(const ValueKey('assignment-card-y')), findsOneWidget);
    expect(picked.name, 'a');
    await tester.tapAt(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(picked.name, 'y');
    for (final t in ButtonTrigger.values) {
      final row = find.byKey(ValueKey('model-assignment-y-${t.name}'));
      expect(find.descendant(of: row, matching: find.text(actions[t.index].title)), findsOneWidget);
      await tester.tap(row);
      await tester.pump();
    }
    expect(edited, ButtonTrigger.values);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Click V2 keeps its four button colors on flat ${brightness.name} paper', (tester) async {
      final device = ZwiftClickV2(scan());
      final model = (await tester.runAsync(() => Controller3DRegistry.loadFor(device)))!;
      final capture = GlobalKey();
      await tester.pumpWidget(
        ShadcnApp(
          theme: BkTheme.build(brightness),
          localizationsDelegates: [
            ...ShadcnLocalizations.localizationsDelegates,
            const OtherLocalizationsDelegate(),
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Center(
            child: RepaintBoundary(
              key: capture,
              child: SizedBox(
                width: 640,
                child: Controller3DViewport(
                  model: model,
                  availableButtons: device.availableButtons,
                  keymap: Keymap(keyPairs: []),
                  selectedButton: null,
                  onButtonSelected: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(capture));
      final pixels = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }))!;

      // Sample only the drawing, excluding the camera controls and hint.
      // Allow antialiasing and small differences between graphics backends.
      final colors = {
        for (final id in ['a', 'b', 'y', 'z']) id: model.buttonsById[id]!.color.toARGB32(),
      };
      final counts = {for (final id in colors.keys) id: 0};
      final histogram = <int, int>{};
      for (var y = 50; y < 240; y++) {
        for (var x = 0; x < 640; x++) {
          final i = (640 * y + x) * 4;
          final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
          if (pixels[i + 3] != 255) continue;
          final rgb = (r << 16) | (g << 8) | b;
          histogram[rgb] = (histogram[rgb] ?? 0) + 1;
          if (x < 320) continue;
          for (final entry in colors.entries) {
            final color = entry.value;
            if ((r - ((color >> 16) & 255)).abs() < 15 &&
                (g - ((color >> 8) & 255)).abs() < 15 &&
                (b - (color & 255)).abs() < 15) {
              counts[entry.key] = counts[entry.key]! + 1;
            }
          }
        }
      }
      final paper = histogram.entries.reduce((a, b) => a.value > b.value ? a : b);
      expect(paper.value, greaterThan(640 * 190 * .75), reason: 'Most of the drawing should be unshaded paper');
      expect(paper.key >> 16, brightness == Brightness.dark ? lessThan(55) : greaterThan(220));
      final frame = ControllerCameraFrame.fromPose(model.overviewCamera, boundary.size);
      for (final entry in counts.entries) {
        final pos = model.buttonsById[entry.key]!.pos;
        final (cx, cy, _) = frame.project(pos.x, pos.y, pos.z);
        var white = 0;
        for (var y = cy.round() - 6; y <= cy.round() + 6; y++) {
          for (var x = cx.round() - 6; x <= cx.round() + 6; x++) {
            final i = (640 * y + x) * 4;
            if (pixels[i] > 240 && pixels[i + 1] > 240 && pixels[i + 2] > 240) white++;
          }
        }
        expect(white, inInclusiveRange(4, 120), reason: 'Missing white letter on ${entry.key}');
        expect(entry.value, greaterThan(100), reason: 'Expected a visible ${entry.key} key in its hardware color');
      }
    });
  }

  testWidgets('Click V2 right side shows the unlock mode card above the 3D cockpit', (tester) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await core.settings.setClickV2OnboardingDone(true);
    await core.settings.setClickV2RightSideOnly(true);
    final puck = ZwiftClickV2RightSide(BleDevice(deviceId: 'right-first', name: 'Zwift Click'))
      ..claimButtons()
      ..isConnected = true;

    await tester.runAsync(() => Controller3DRegistry.loadFor(puck));
    await tester.pumpWidget(
      ShadcnApp(
        theme: BkTheme.build(Brightness.light),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: BkComponentThemes(child: ControllerSettingsPage(device: puck)),
      ),
    );
    await tester.pumpAndSettle();

    final toggle = find.byType(UnlockToggle);
    final cockpit = find.byType(Cockpit3DMappingView);
    expect(toggle, findsOneWidget);
    expect(cockpit, findsOneWidget);
    expect(tester.getRect(toggle).bottom, lessThan(tester.getRect(cockpit).top));
  });
}
