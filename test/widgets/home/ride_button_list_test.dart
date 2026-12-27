// Ride's list of buttons beside (or under) the pods: a button whose action
// sits on another trigger than a single click names that trigger under the
// button's name, and the action alone reads whole at the row's end.
import 'dart:ui' show PointerDeviceKind;

import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart' show OtherLocalizationsDelegate;
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/widgets/home/your_buttons.dart';
import 'package:bike_control/widgets/controller/controller_3d_ink.dart';
import 'package:bike_control/widgets/controller/controller_3d_model.dart';
import 'package:bike_control/widgets/controller/controller_3d_viewport.dart';
import 'package:bike_control/widgets/controller/controller_assignment_card.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../helpers/text_breaks.dart';
import '../../widget_snapshot.dart';

void main() {
  // Keep the 280 ms hover animation and interrupted drag on a test clock.
  TestWidgetsFlutterBinding.ensureInitialized();
  const left = ZwiftButtons.navigationLeft;
  const right = ZwiftButtons.navigationRight;

  Future<AppLocalizations> pump(
    WidgetTester tester, {
    KeyPair? extra,
    bool singleClick = false,
    bool rightPod = false,
    bool ride = false,
    double width = 390,
    double topPadding = 0,
  }) async {
    await AppLocalizations.load(const Locale('de'));
    addTearDown(() => AppLocalizations.load(const Locale('en')));
    final keymap = Keymap(
      keyPairs: [
        KeyPair(
          buttons: [left],
          physicalKey: null,
          logicalKey: null,
          inGameAction: InGameAction.steerLeft,
          trigger: ButtonTrigger.longPress,
        ),
        KeyPair(buttons: [right], physicalKey: null, logicalKey: null, inGameAction: InGameAction.shiftUp),
        KeyPair(
          buttons: [right],
          physicalKey: null,
          logicalKey: null,
          inGameAction: InGameAction.shiftDown,
          trigger: ButtonTrigger.doubleClick,
        ),
        ?extra,
      ],
    );
    final device = ride
        ? ZwiftRide(BleDevice(name: "Zwift Ride", deviceId: "ride"))
        : rightPod
        ? ZwiftClickV2RightSide(BleDevice(name: 'Click Right', deviceId: 'right'))
        : singleClick
        ? ZwiftClickV2LeftSide(BleDevice(name: 'Click', deviceId: 'click'))
        : ZwiftPlay(
            BleDevice(name: 'Zwift Play', deviceId: 'list'),
            deviceType: ZwiftDeviceType.playLeft,
          );
    tester.view.physicalSize = Size(width, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ShadcnApp(
        locale: const Locale('de'),
        localizationsDelegates: [
          ...ShadcnLocalizations.localizationsDelegates,
          const OtherLocalizationsDelegate(),
          AppLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        theme: BkTheme.build(Brightness.dark),
        home: Scaffold(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(top: topPadding),
            child: ControllerButtonsCard(
              device: device,
              keymap: keymap,
              presses: ValueNotifier((button: null, generation: 0, trigger: null)),
              onUpdate: () {},
              onEdit: () {},
              showButtonList: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();
    return AppLocalizations.current;
  }

  setUpAll(() async {
    await ensureSnapshotAppState();
    // Resolve shared asset futures outside the per-test fake clock.
    await Controller3DModel.load(Controller3DRegistry.play);
    await Controller3DModel.load(Controller3DRegistry.zwiftRideMeshAsset);
    await Controller3DModel.load(Controller3DRegistry.click);
  });

  testWidgets('Ride groups actions and idle buttons by physical hood when space permits', (tester) async {
    await pump(
      tester,
      ride: true,
      width: 530,
      extra: KeyPair(
        buttons: [ZwiftButtons.a],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.shiftDown,
      ),
    );
    Rect row(String name) => tester.getRect(find.byKey(ValueKey('ride-button-row-$name')));
    expect(find.text('Links'), findsOneWidget);
    expect(find.text('Rechts'), findsOneWidget);
    expect(row('navigationRight').top, row('a').top);
    expect(row('navigationRight').right, lessThan(row('a').left));
    expect(row('navigationRight-doubleClick').left, row('navigationRight').left);
    expect(row('navigationUp').left, lessThan(265));
    expect(row('b').left, greaterThan(265));
    tester.view.physicalSize = const Size(390, 1400);
    await tester.pump();
    expect(find.text('Links'), findsNothing);
    expect(row('navigationRight').left, row('a').left);
    expect(row('navigationRight').bottom, lessThanOrEqualTo(row('a').top));
  });

  testWidgets('list hover previews actions and idle controls then restores the camera', (tester) async {
    await pump(tester, ride: true, width: 530);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
    ControllerInkScene scene() => (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
    Controller3DViewport view() => tester.widget<Controller3DViewport>(find.byType(Controller3DViewport));
    final initial = scene().frame;
    final pos = view().model.buttonsById['navigationRight']!.pos;
    double scale(ControllerCameraFrame frame) => frame.focal / frame.project(pos.x, pos.y, pos.z).$3;
    Future<void> hover(String id) async {
      await mouse.moveTo(tester.getCenter(find.byKey(ValueKey('ride-button-row-$id'))));
      await tester.pump();
      expect(view().listPreview?.name, id.split('-').first);
      expect(view().selectedButton, isNull);
      expect(find.byType(ControllerAssignmentCard), findsNothing);
    }

    await hover('navigationRight-doubleClick');
    await tester.pump(const Duration(milliseconds: 80));
    final midway = scale(scene().frame);
    await tester.pumpAndSettle();
    expect(midway, greaterThan(scale(initial)));
    expect(scale(scene().frame), greaterThan(midway));
    expect(scale(scene().frame) / scale(initial), closeTo(1.18, .001));
    await hover('paddleRightInward');
    await tester.pumpAndSettle();
    expect(scene().focusSeams.getBounds().isEmpty, isFalse);
    for (final button in view().availableButtons) {
      await hover(button.name);
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(ValueKey('controller-focus-${button.name}')), findsOneWidget, reason: button.name);
      if (button.name.startsWith('powerUp')) {
        final model = view().model;
        final anchor = model.buttonsById[button.name]!;
        final (x, y, _) = scene().frame.project(anchor.pos.x, anchor.pos.y, anchor.pos.z);
        expect(scene().buttonAt(model, Offset(x, y)), button.name);
        expect(Offset(x, y), within(distance: 1, from: tester.getSize(canvas).center(Offset.zero)));
        final ring = find.byKey(ValueKey('controller-focus-${button.name}'));
        expect(scene().buttonAt(model, tester.getCenter(ring) - tester.getTopLeft(canvas)), button.name);
      }
    }
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(view().listPreview, isNull);
    expect(scene().frame.eye.x, initial.eye.x);
    expect(scene().frame.focal, initial.focal);

    await hover('navigationRight');
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(canvas));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.drag(canvas, const Offset(45, 0));
    await tester.pumpAndSettle();
    // A drag cancels the preview's zoom and fits the whole rotated model.
    final size = tester.getSize(canvas);
    final frame = scene().frame;
    final bounds = (Offset.zero & size).deflate(13.9);
    for (final part in view().model.parts) {
      final vertices = part.vertices;
      for (var i = 0; i < vertices.length; i += 3) {
        final (x, y, _) = frame.project(vertices[i], vertices[i + 1], vertices[i + 2]);
        if (!bounds.contains(Offset(x, y))) fail('Dragged overview clipped ${part.name} at ($x, $y)');
      }
    }
    expect(find.text('Übersicht'), findsOneWidget);
    await tester.tap(find.text('Übersicht'));
    await tester.pumpAndSettle();
    expect(scene().frame.focal, initial.focal);
    expect(scene().frame.cx, initial.cx);
    expect(scene().frame.cy, initial.cy);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('popup follows each row, idle glyph and projected control on desktop', (tester) async {
    await pump(tester, width: 950, topPadding: 240);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final popup = find.byType(ControllerAssignmentCard);
    Future<void> checkAnchor(Rect anchor, {bool above = false}) async {
      await tester.tapAt(anchor.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final card = tester.getRect(popup);
      final gap = above ? anchor.top - card.bottom : card.top - anchor.bottom;
      expect(gap, inInclusiveRange(0, 10), reason: 'card $card, anchor $anchor');
      final inset = card.width / 2 + 12;
      expect(card.center.dx, closeTo(anchor.center.dx.clamp(inset, 950 - inset), 2));
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(popup, findsNothing);
    }

    for (final id in ['navigationRight', 'navigationRight-doubleClick', 'navigationUp']) {
      await checkAnchor(tester.getRect(find.byKey(ValueKey('ride-button-row-$id'))));
    }
    final view = tester.widget<Controller3DViewport>(find.byType(Controller3DViewport));
    final canvas = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ControllerInkPainter);
    final scene = (tester.widget<CustomPaint>(canvas).painter! as ControllerInkPainter).scene;
    final pos = view.model.buttonsById['navigationUp']!.pos;
    final (x, y, _) = scene.frame.project(pos.x, pos.y, pos.z);
    await checkAnchor(Rect.fromCenter(center: tester.getTopLeft(canvas) + Offset(x, y), width: 32, height: 32));

    final idle = find.byKey(const ValueKey('ride-button-row-navigationUp'));
    tester.view.physicalSize = Size(950, tester.getRect(idle).bottom + 30);
    await tester.pump();
    await checkAnchor(tester.getRect(idle), above: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final rightPod in [false, true]) {
    testWidgets('a single Click stays in one column on desktop (right: $rightPod)', (tester) async {
      await pump(tester, singleClick: true, rightPod: rightPod, width: 1050);
      expect(find.text('Links'), findsNothing);
      expect(find.text('Rechts'), findsNothing);
      expect(tester.getSize(find.byKey(const ValueKey('ride-button-list'))).width, greaterThan(440));
    });
  }

  for (final width in [390.0, 677.0]) {
    testWidgets('single Click at $width keeps the list readable', (tester) async {
      await pump(tester, singleClick: true, width: width);
      final model = tester.getRect(find.byKey(const ValueKey('ride-model-area')));
      final list = tester.getRect(find.byKey(const ValueKey('ride-button-list')));
      if (width == 390) {
        expect(list.top, greaterThan(model.bottom));
      } else {
        expect(list.left, greaterThan(model.right));
        expect(list.width, greaterThanOrEqualTo(300));
        expect(model.height, greaterThan(210));
      }
    });
  }

  testWidgets('a long press sits under its gesture heading, the action alone on its line', (tester) async {
    final l = await pump(tester);
    // Its only gesture: the line carries the button's plain key.
    final line = find.byKey(ValueKey('ride-button-row-${left.name}'));
    expect(find.descendant(of: line, matching: find.text(l.actionSteerLeft)), findsOneWidget);
    final heading = find.byKey(ValueKey('ride-button-group-${ButtonTrigger.longPress.name}'));
    expect(find.descendant(of: heading, matching: find.text(l.triggerLongPress)), findsOneWidget);
    expect(tester.getRect(line).top, greaterThanOrEqualTo(tester.getRect(heading).bottom - 1));
    // No name: the glyph says which button.
    expect(find.text(left.plainName), findsNothing);
  });

  testWidgets('a single click has no subtitle', (tester) async {
    final l = await pump(tester);
    final row = find.byKey(ValueKey('ride-button-row-${right.name}'));
    expect(find.descendant(of: row, matching: find.text(InGameAction.shiftUp.title)), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text(l.triggerSingleClick)), findsNothing);
  });

  testWidgets('a double click is listed under its heading, after the single clicks', (tester) async {
    final l = await pump(tester);
    final single = find.byKey(ValueKey('ride-button-row-${right.name}'));
    final double = find.byKey(ValueKey('ride-button-row-${right.name}-${ButtonTrigger.doubleClick.name}'));
    expect(find.descendant(of: single, matching: find.text(InGameAction.shiftUp.title)), findsOneWidget);
    expect(find.descendant(of: double, matching: find.text(InGameAction.shiftDown.title)), findsOneWidget);
    final heading = find.byKey(ValueKey('ride-button-group-${ButtonTrigger.doubleClick.name}'));
    expect(find.descendant(of: heading, matching: find.text(l.triggerDoubleClick)), findsOneWidget);
    expect(tester.getRect(heading).top, greaterThanOrEqualTo(tester.getRect(single).bottom - 1));
    expect(tester.getRect(double).top, greaterThanOrEqualTo(tester.getRect(heading).bottom - 1));
  });

  testWidgets('buttons that do nothing fold into one line of glyphs', (tester) async {
    final l = await pump(tester);
    final idle = find.byKey(const ValueKey('ride-button-list-idle'));
    expect(find.descendant(of: idle, matching: find.text(l.noActionAssigned)), findsOneWidget);
    // The Play's d-pad up and down and the rest carry nothing here.
    expect(
      find.descendant(
        of: idle,
        matching: find.byKey(ValueKey('ride-button-row-${ZwiftButtons.navigationUp.name}')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a long action wraps between words, never inside one', (tester) async {
    // "Headwind-Geschwindigkeit erhöhen" broke as "Headwind-Ges" / "chwindigkeit".
    await pump(
      tester,
      extra: KeyPair(
        buttons: [right],
        physicalKey: null,
        logicalKey: null,
        inGameAction: InGameAction.headwindSpeedInc,
        trigger: ButtonTrigger.longPress,
      ),
    );
    expectReadsWhole(tester, find.byKey(const ValueKey('ride-button-list')));
  });

  test("a button's device id is left off while no other controller has that button", () {
    const button = ControllerButton('shiftUp', sourceDeviceId: 'AA:BB:C9:E9');
    expect(button.displayName, 'Shift Up');
  });
}
