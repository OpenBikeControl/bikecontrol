import 'dart:async';
import 'dart:math' show pi;
import 'dart:ui';

import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:bike_control/services/screen_actions/junction_finder.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_screen.dart';

ScreenActions actionsOn(FakeScreen screen) =>
    ScreenActions(screen, settle: Duration.zero, pageChange: Duration.zero)
      ..findElements = (frame) async => ElementFinder.find(frame);

/// A ride at a junction. Taps are in window points, twice the frame's pixels.
class Junction extends FakeScreen {
  static const ways = {
    JunctionDirection.left: 356.0,
    JunctionDirection.straight: 480.0,
    JunctionDirection.right: 604.0,
  };

  JunctionDirection chosen = JunctionDirection.left;
  int ignoredTaps;

  Junction({this.ignoredTaps = 0}) : super(() => throw UnimplementedError()) {
    paint = () {
      final p = Painting();
      paintRide(p);
      for (final MapEntry(key: direction, value: x) in ways.entries) {
        paintTile(p, direction, Offset(x, 408), chosen: chosen == direction);
      }
      return p.frame();
    };
    onTap = (point) {
      if (ignoredTaps-- > 0) return;
      for (final MapEntry(key: direction, value: x) in ways.entries) {
        if ((point - Offset(x * 2, 816)).distance < 10) chosen = direction;
      }
    };
  }
}

/// A ride with the extra buttons, which a tap opens and closes.
class Ride extends FakeScreen {
  bool open = false;
  bool erg = true;
  final bool workout;

  Ride({this.workout = true}) : super(() => throw UnimplementedError()) {
    paint = () {
      final p = Painting();
      paintRide(p, moreOpen: open, workout: workout, erg: erg);
      return p.frame();
    };
    onTap = (point) {
      if ((point.dx - 331).abs() < 12) open = !open;
      if ((point.dx - 1190).abs() < 12 && open) erg = true;
      if ((point.dx - 1244).abs() < 12 && open) erg = false;
    };
  }
}

/// A ride whose smiley opens the wheel with the emotes, which picking one shuts.
class Emotes extends FakeScreen {
  bool open = false;
  int ignoredTaps;
  final List<int> played = [];

  Emotes({this.ignoredTaps = 0, Color background = const Color(0xFF404A40)}) : super(() => throw UnimplementedError()) {
    paint = () {
      final p = Painting(background: background);
      paintRide(p);
      paintEmotes(p, open: open);
      return p.frame();
    };
    onTap = (point) {
      if (ignoredTaps-- > 0) return;
      final fromMiddle = point - const Offset(960, 600);
      if ((point.dx - 267).abs() < 12 && point.dy > 1100) {
        open = !open;
      } else if (open && fromMiddle.distance > 160 && fromMiddle.distance < 270) {
        played.add(((fromMiddle.direction + pi / 2) % (2 * pi) / (2 * pi / 7)).round() + 1);
        open = false;
      }
    };
  }
}

void main() {
  group('emotes', () {
    test('the wheel opens, then the emote on it is tapped', () async {
      for (var value = 1; value <= 7; value++) {
        final screen = Emotes();
        expect(await actionsOn(screen).perform(InGameAction.emote, value: value), ScreenOutcome.done);
        expect(screen.played, [value]);
        expect(screen.taps, hasLength(2));
      }
    });

    test('an open wheel is not closed again', () async {
      final screen = Emotes()..open = true;
      expect(await actionsOn(screen).perform(InGameAction.emote, value: 4), ScreenOutcome.done);
      expect(screen.played, [4]);
      expect(screen.taps, hasLength(1));
    });

    test('taps again while the last emote still plays', () async {
      final screen = Emotes(ignoredTaps: 1);
      expect(await actionsOn(screen).perform(InGameAction.emote, value: 2), ScreenOutcome.done);
      expect(screen.played, [2]);
    });

    test('a second press right after one is dropped', () async {
      final screen = Emotes();
      final actions = actionsOn(screen);
      await actions.perform(InGameAction.emote, value: 2);
      expect(await actions.perform(InGameAction.emote, value: 3), ScreenOutcome.busy);
      expect(screen.played, [2]);
      expect(screen.taps, hasLength(2));
    });

    test('nothing is picked when the wheel stays shut, or it is dark out', () async {
      for (final background in [const Color(0xFF404A40), const Color(0xFF080808)]) {
        final screen = Emotes(ignoredTaps: 9, background: background);
        expect(await actionsOn(screen).perform(InGameAction.emote, value: 2), ScreenOutcome.noReaction);
        expect(screen.played, isEmpty);
        expect(screen.taps, hasLength(2));
      }
    });

    test('needs a ride and one of the seven', () async {
      final menu = FakeScreen(() => Painting().frame());
      expect(await actionsOn(menu).perform(InGameAction.emote, value: 1), ScreenOutcome.noRide);
      final screen = Emotes();
      for (final value in [null, 0, 8]) {
        expect(await actionsOn(screen).perform(InGameAction.emote, value: value), ScreenOutcome.notHandled);
      }
      expect([...menu.taps, ...screen.taps], isEmpty);
    });
  });

  group('junction', () {
    test('every press goes one way further, and round again', () async {
      final screen = Junction();
      final actions = actionsOn(screen);
      final went = <JunctionDirection>[];
      for (var i = 0; i < 3; i++) {
        expect(await actions.perform(InGameAction.junctionNext), ScreenOutcome.done);
        went.add(screen.chosen);
      }
      expect(went, [JunctionDirection.straight, JunctionDirection.right, JunctionDirection.left]);
      expect(screen.taps, hasLength(3));
    });

    test('a second press during the first one counts', () async {
      final screen = Junction();
      final actions = actionsOn(screen);
      final first = actions.perform(InGameAction.junctionNext);
      expect(await actions.perform(InGameAction.junctionNext), ScreenOutcome.busy);
      expect(await first, ScreenOutcome.done);
      expect(screen.chosen, JunctionDirection.right);
    });

    test('taps again when the first tap got lost', () async {
      final screen = Junction(ignoredTaps: 1);
      expect(await actionsOn(screen).perform(InGameAction.junctionNext), ScreenOutcome.done);
      expect(screen.chosen, JunctionDirection.straight);
      expect(screen.taps, hasLength(2));
    });

    test('says so when nothing happens', () async {
      final screen = Junction(ignoredTaps: 9);
      expect(await actionsOn(screen).perform(InGameAction.junctionNext), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(2));
    });

    test('never taps without a junction', () async {
      final ride = Ride();
      expect(await actionsOn(ride).perform(InGameAction.junctionNext), ScreenOutcome.noJunction);
      expect(ride.taps, isEmpty);
    });
  });

  group('extra buttons', () {
    test('ERG flips and the buttons close again', () async {
      final screen = Ride();
      final actions = actionsOn(screen);
      expect(await actions.perform(InGameAction.ergToggle), ScreenOutcome.done);
      expect(screen.erg, isFalse);
      expect(screen.open, isFalse);
      expect(await actions.perform(InGameAction.ergToggle), ScreenOutcome.done);
      expect(screen.erg, isTrue);
    });

    test('stay open when the rider had them open', () async {
      final screen = Ride()..open = true;
      expect(await actionsOn(screen).perform(InGameAction.ergToggle), ScreenOutcome.done);
      expect(screen.open, isTrue);
    });

    test('ERG and skip need a workout', () async {
      final screen = Ride(workout: false);
      expect(await actionsOn(screen).perform(InGameAction.ergToggle), ScreenOutcome.noWorkout);
      expect(await actionsOn(screen).perform(InGameAction.skipInterval), ScreenOutcome.noWorkout);
      expect(screen.open, isFalse);
    });

    test('the U-turn button sits elsewhere in a workout', () async {
      final free = Ride(workout: false), workout = Ride();
      await actionsOn(free).perform(InGameAction.uturn);
      await actionsOn(workout).perform(InGameAction.uturn);
      expect(free.taps[1].dx, closeTo(960 - 114, 4));
      expect(workout.taps[1].dx, closeTo(960 - 254, 4));
    });

    test('are not looked for outside a ride', () async {
      final screen = FakeScreen(() => Painting(background: const Color(0xFFF2F3F7)).frame());
      expect(await actionsOn(screen).perform(InGameAction.ergToggle), ScreenOutcome.noRide);
      expect(screen.taps, isEmpty);
    });
  });

  group('workout intensity', () {
    late FakeScreen screen;
    late int level;

    setUp(() {
      level = 10;
      screen = FakeScreen(() {
        final p = Painting();
        paintRide(p);
        paintIntensity(p, level: level);
        return p.frame();
      });
      screen.onTap = (point) => level = (level + (point.dx > 200 ? 1 : -1)).clamp(8, 12);
    });

    test('goes up and down one step a press', () async {
      final actions = actionsOn(screen);
      expect(await actions.perform(InGameAction.workoutIntensityUp), ScreenOutcome.done);
      expect(level, 11);
      expect(await actions.perform(InGameAction.workoutIntensityDown), ScreenOutcome.done);
      expect(level, 10);
      expect(screen.taps, hasLength(2));
    });

    test('quick presses all count', () async {
      final actions = actionsOn(screen);
      final first = actions.perform(InGameAction.workoutIntensityUp);
      await actions.perform(InGameAction.workoutIntensityUp);
      expect(await first, ScreenOutcome.done);
      expect(level, 12);
    });

    test('taps once only, even where it cannot go further', () async {
      level = 12;
      expect(await actionsOn(screen).perform(InGameAction.workoutIntensityUp), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(1));
    });

    test('needs a workout', () async {
      final ride = Ride(workout: false);
      expect(await actionsOn(ride).perform(InGameAction.workoutIntensityUp), ScreenOutcome.noWorkout);
      expect(ride.taps, isEmpty);
    });
  });

  group('power or heart rate target', () {
    late FakeScreen screen;
    late int level;

    setUp(() {
      level = 10;
      screen = FakeScreen(() {
        final p = Painting();
        paintRide(p);
        paintTarget(p, level: level);
        return p.frame();
      });
      // The plus is the one at the edge of the window.
      screen.onTap = (point) => level = (level + (point.dx > 1700 ? 1 : -1)).clamp(8, 12);
    });

    test('the intensity buttons change it one step a press', () async {
      final actions = actionsOn(screen);
      expect(await actions.perform(InGameAction.workoutIntensityUp), ScreenOutcome.done);
      expect(level, 11);
      expect(await actions.perform(InGameAction.workoutIntensityDown), ScreenOutcome.done);
      expect(level, 10);
      expect(screen.taps, hasLength(2));
      expect((screen.taps.first - const Offset(1857, 1131)).distance, lessThan(4));
      expect((screen.taps.last - const Offset(1553, 1131)).distance, lessThan(4));
    });

    test('taps once only, even where it cannot go further', () async {
      level = 12;
      expect(await actionsOn(screen).perform(InGameAction.workoutIntensityUp), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(1));
    });

    test('the gear buttons in its place are left alone', () async {
      final ride = FakeScreen(() {
        final p = Painting();
        paintRide(p);
        paintGears(p);
        return p.frame();
      });
      expect(await actionsOn(ride).perform(InGameAction.workoutIntensityUp), ScreenOutcome.noWorkout);
      expect(ride.taps, isEmpty);
    });

    test('a workout keeps its own intensity', () async {
      var intensity = 10;
      final workout = FakeScreen(() {
        final p = Painting();
        paintRide(p);
        paintIntensity(p, level: intensity);
        paintTarget(p);
        return p.frame();
      });
      workout.onTap = (point) => intensity++;
      expect(await actionsOn(workout).perform(InGameAction.workoutIntensityUp), ScreenOutcome.done);
      expect(workout.taps.single.dx, lessThan(1000));
    });
  });

  group('reward page', () {
    late FakeScreen screen;
    late ScreenActions actions;
    var open = true;

    setUp(() {
      open = true;
      screen = FakeScreen(() {
        final p = Painting(background: const Color(0xFFB9BCC0));
        if (open) paintReward(p);
        return p.frame();
      });
      screen.onTap = (point) => open = false;
      actions = actionsOn(screen);
    });

    tearDown(() => actions.dispose());

    test('select closes it with a tap beside the rewards', () async {
      expect(await actions.perform(InGameAction.select), ScreenOutcome.done);
      expect(screen.taps, isEmpty);
      // The frame goes round the level, not round a reward.
      expect((screen.frame!.center - const Offset(960, 186)).distance, lessThan(6));
      expect(await actions.perform(InGameAction.select), ScreenOutcome.done);
      expect(screen.taps.single, const Offset(400, 1120));
      expect(open, isFalse);
    });

    test('moving the frame leaves it on the page', () async {
      await actions.perform(InGameAction.down);
      final frame = screen.frame;
      expect(await actions.perform(InGameAction.down), ScreenOutcome.done);
      expect(screen.frame, frame);
      expect(screen.taps, isEmpty);
    });
  });

  group('menu button', () {
    late FakeScreen screen;
    late ScreenActions actions;
    const resume = Rect.fromLTWH(340, 200, 200, 150);
    // The blue Menu button of the ride, in window points.
    const menuButton = Offset(93, 1151);

    ScreenFrame ride() {
      final p = Painting();
      paintRide(p);
      return p.frame();
    }

    ScreenFrame menuPage() {
      final p = Painting(background: const Color(0xFFF2F3F7));
      p.fill(resume, const Color(0xFF445ACD));
      return p.frame();
    }

    setUp(() {
      screen = FakeScreen(ride);
      actions = actionsOn(screen);
    });

    tearDown(() => actions.dispose());

    test('opens the menu of a ride, and frames it', () async {
      screen.onTap = (point) {
        if ((point - menuButton).distance < 20) screen.paint = menuPage;
      };
      expect(actions.handles(InGameAction.menu), isTrue);
      expect(await actions.perform(InGameAction.menu), ScreenOutcome.done);
      expect((screen.taps.single - menuButton).distance, lessThan(6));
      expect(actions.menuActive, isTrue);
      expect((screen.frame!.center - resume.center * 2).distance, lessThan(6));
    });

    test('says so when the ride stays', () async {
      expect(await actions.perform(InGameAction.menu), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(1));
      expect(actions.menuActive, isFalse);
    });

    test('is left to the connection without a ride', () async {
      screen.paint = menuPage;
      expect(await actions.perform(InGameAction.menu), ScreenOutcome.notHandled);
      expect(screen.taps, isEmpty);
    });
  });

  group('menus', () {
    late FakeScreen screen;
    late ScreenActions actions;
    const left = Rect.fromLTWH(100, 200, 200, 150), right = Rect.fromLTWH(340, 200, 200, 150);

    setUp(() {
      screen = FakeScreen(() {
        final p = Painting(background: const Color(0xFFF2F3F7));
        p.fill(const Rect.fromLTWH(0, 0, 70, 70), const Color(0xFF3B4350));
        p.fill(left, const Color(0xFFDD6B35));
        p.fill(right, const Color(0xFF445ACD));
        return p.frame();
      });
      actions = actionsOn(screen);
    });

    bool frames(Rect rect) => (screen.frame!.center - rect.center * 2).distance < 6;

    tearDown(() => actions.dispose());

    test('the first press shows the frame, the next ones move it', () async {
      expect(await actions.perform(InGameAction.down), ScreenOutcome.done);
      expect(frames(right), isTrue);
      expect(await actions.perform(InGameAction.steerLeft), ScreenOutcome.done);
      expect(frames(left), isTrue);
      expect(screen.taps, isEmpty);
    });

    test('select presses nothing when the frame went while the picture was taken', () async {
      await actions.perform(InGameAction.down);
      final page = screen.paint;
      screen.paint = () {
        // As its timeout does.
        unawaited(actions.dispose());
        return page();
      };
      expect(await actions.perform(InGameAction.select), ScreenOutcome.notHandled);
      expect(screen.taps, isEmpty);
    });

    test('it starts on the main button of the page', () async {
      const mainButton = Rect.fromLTWH(700, 540, 200, 40);
      final page = screen.paint;
      screen.paint = () {
        final p = Painting(background: const Color(0xFFF2F3F7));
        p.rgba.setAll(0, page().rgba);
        // Pages lead on at the right; the other one may delete something.
        p.fill(const Rect.fromLTWH(330, 540, 260, 44), const Color(0xFFF0C846));
        // A badge in the same colour is no button.
        p.fill(const Rect.fromLTWH(600, 200, 160, 160), const Color(0xFFF0C846));
        p.fill(mainButton, const Color(0xFFF0C846));
        return p.frame();
      };
      await actions.perform(InGameAction.down);
      expect(frames(mainButton), isTrue);
    });

    test('select presses what is framed', () async {
      await actions.perform(InGameAction.select);
      expect(screen.taps, isEmpty);
      await actions.perform(InGameAction.select);
      expect((screen.taps.single - right.center * 2).distance, lessThan(6));
    });

    test('after select the frame waits for the new page to stand still', () async {
      await actions.perform(InGameAction.select);
      var x = 800.0;
      screen.onTap = (_) => screen.paint = () {
        final p = Painting(background: const Color(0xFFF2F3F7));
        p.fill(Rect.fromLTWH(x, 100, 300, 300), const Color(0xFFDD6B35));
        x = x > 400 ? x - 200 : 400;
        return p.frame();
      };
      await actions.perform(InGameAction.select);
      expect(frames(const Rect.fromLTWH(400, 100, 300, 300)), isTrue);
    });

    test('select presses nothing when something else is there by now', () async {
      await actions.perform(InGameAction.select);
      screen.paint = () {
        final p = Painting(background: const Color(0xFFF2F3F7));
        p.fill(const Rect.fromLTWH(340, 200, 200, 150), const Color(0xFFDD6B35));
        return p.frame();
      };
      await actions.perform(InGameAction.select);
      expect(screen.taps, isEmpty);
      await actions.perform(InGameAction.select);
      expect(screen.taps, hasLength(1));
    });

    test('back presses the arrow in the corner', () async {
      screen.onTap = (_) => screen.paint = () => Painting(background: const Color(0xFF203040)).frame();
      expect(await actions.perform(InGameAction.back), ScreenOutcome.done);
      expect(screen.taps.single.dx, lessThan(140));
      expect(screen.taps.single.dy, lessThan(140));
    });

    test('back presses the cross of a dialog', () async {
      const cross = Rect.fromLTWH(900, 84, 30, 30), other = Rect.fromLTWH(850, 84, 30, 30);
      void button(Painting p, Rect r, List<List<Offset>> lines) {
        p.fill(r, const Color(0xFFDDE0E8));
        for (final l in lines) {
          p.line([for (final o in l) r.center + o * 5], 2, const Color(0xFF2A3038));
        }
      }

      screen.paint = () {
        final p = Painting(background: const Color(0xFFF2F3F7));
        // A plus is something else.
        button(p, other, const [
          [Offset(-1, 0), Offset(1, 0)],
          [Offset(0, -1), Offset(0, 1)],
        ]);
        button(p, cross, const [
          [Offset(-1, -1), Offset(1, 1)],
          [Offset(-1, 1), Offset(1, -1)],
        ]);
        return p.frame();
      };
      screen.onTap = (_) => screen.paint = () => Painting(background: const Color(0xFF203040)).frame();
      expect(await actions.perform(InGameAction.back), ScreenOutcome.done);
      expect((screen.taps.single - cross.center * 2).distance, lessThan(6));
    });

    test('back presses a cross without a button around it, not the arrow behind the dialog', () async {
      const cross = Offset(690, 90);
      final page = screen.paint;
      screen.paint = () {
        final p = Painting(background: const Color(0xFF8E9096));
        p.fill(const Rect.fromLTWH(0, 0, 60, 50), const Color(0xFF70747C));
        p.fill(const Rect.fromLTWH(250, 70, 460, 400), const Color(0xFFFFFFFF));
        for (final l in const [
          [Offset(-1, -1), Offset(1, 1)],
          [Offset(-1, 1), Offset(1, -1)],
        ]) {
          p.line([for (final o in l) cross + o * 5], 2, const Color(0xFF2A3038));
        }
        return p.frame();
      };
      screen.onTap = (point) {
        if ((point - cross * 2).distance < 12) screen.paint = page;
      };
      expect(await actions.perform(InGameAction.back), ScreenOutcome.done);
      expect((screen.taps.single - cross * 2).distance, lessThan(6));
    });

    test('back says so when the page stays', () async {
      expect(await actions.perform(InGameAction.back), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(1));
    });

    test('back is not taken in by a figure that moves on the page', () async {
      final page = screen.paint;
      screen.paint = () {
        final frame = page();
        final p = Painting()..rgba.setAll(0, frame.rgba);
        final shade = 100 + screen.looks * 15;
        p.fill(const Rect.fromLTWH(740, 250, 120, 240), Color.fromARGB(255, shade, shade, shade));
        return p.frame();
      };
      expect(await actions.perform(InGameAction.back), ScreenOutcome.noReaction);
      expect(screen.taps, hasLength(1));
    });

    test('steering is left alone until the frame shows', () async {
      expect(actions.handles(InGameAction.steerLeft), isFalse);
      expect(await actions.perform(InGameAction.steerLeft), ScreenOutcome.notHandled);
      expect(screen.looks, 0);
    });

    test('the frame goes once a ride is on screen', () async {
      await actions.perform(InGameAction.down);
      screen.paint = () {
        final p = Painting();
        paintRide(p);
        return p.frame();
      };
      expect(await actions.perform(InGameAction.steerLeft), ScreenOutcome.notHandled);
      expect(screen.frame, isNull);
      expect(actions.menuActive, isFalse);
    });

    test('the frame goes when looking fails', () async {
      await actions.perform(InGameAction.down);
      screen.failure = const ScreenException(ScreenProblem.appNotVisible);
      await expectLater(actions.perform(InGameAction.down), throwsA(isA<ScreenException>()));
      expect(screen.frame, isNull);
      screen.failure = null;
      expect(await actions.perform(InGameAction.down), ScreenOutcome.done);
    });
  });
}
