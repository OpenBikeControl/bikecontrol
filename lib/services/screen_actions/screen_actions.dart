import 'dart:async';
import 'dart:ui';

import 'package:bike_control/main.dart';
import 'package:bike_control/services/screen_actions/element_finder.dart';
import 'package:bike_control/services/screen_actions/junction_finder.dart';
import 'package:bike_control/services/screen_actions/ride_hud.dart';
import 'package:bike_control/services/screen_actions/reward_screen.dart';
import 'package:bike_control/services/screen_actions/screen_driver.dart';
import 'package:bike_control/services/screen_actions/screen_frame.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';

enum ScreenOutcome {
  done,

  /// Not for this screen: the press goes on to wherever else it can.
  notHandled,

  /// A press is still being carried out.
  busy,
  noRide,
  noJunction,
  noWorkout,

  /// The button was pressed, but the screen didn't change.
  noReaction,
  nothingToSelect,
  noBackButton,
}

/// Presses MyWhoosh's own on-screen buttons for actions it has no key for.
///
/// Every press looks at the screen first and presses only what it found, then
/// looks again. Nothing is remembered between presses but the place of the
/// menu frame: the buttons move with the window, the workout and the labels.
class ScreenActions {
  final ScreenDriver driver;

  /// Time for the trainer app to draw its reaction to a tap.
  final Duration settle;

  /// Time for a new menu page to come in.
  final Duration pageChange;

  ScreenActions(
    this.driver, {
    this.settle = const Duration(milliseconds: 120),
    this.pageChange = const Duration(milliseconds: 600),
  });

  static const rideActions = {
    InGameAction.junctionNext,
    InGameAction.workoutIntensityUp,
    InGameAction.workoutIntensityDown,
    InGameAction.ergToggle,
    InGameAction.uturn,
    InGameAction.skipInterval,
    InGameAction.pause,
  };

  /// What only a ride has. The emotes have keys too, so whether they are played
  /// on the screen is up to the platform.
  static bool isForRide(InGameAction? action) => rideActions.contains(action) || action == InGameAction.emote;

  /// What steps through the menus, as offered for a button.
  static const offeredMenuActions = {
    InGameAction.up,
    InGameAction.down,
    InGameAction.navigateLeft,
    InGameAction.navigateRight,
    InGameAction.select,
    InGameAction.back,
    InGameAction.menu,
  };

  /// Every action a rider can pick for pressing on the screen.
  static const offeredActions = {...rideActions, ...offeredMenuActions};

  static const _moves = {
    InGameAction.up: (0, -1),
    InGameAction.openActionBar: (0, -1),
    InGameAction.down: (0, 1),
    InGameAction.uturn: (0, 1),
    InGameAction.navigateLeft: (-1, 0),
    InGameAction.steerLeft: (-1, 0),
    InGameAction.navigateRight: (1, 0),
    InGameAction.steerRight: (1, 0),
  };

  static const menuActions = {
    InGameAction.up,
    InGameAction.openActionBar,
    InGameAction.down,
    InGameAction.uturn,
    InGameAction.navigateLeft,
    InGameAction.steerLeft,
    InGameAction.navigateRight,
    InGameAction.steerRight,
    InGameAction.select,
    InGameAction.back,
  };

  /// Steering has to reach the trainer app without delay, so these only move
  /// the menu frame once it is showing. See [showMenuFrame].
  static const steering = {InGameAction.steerLeft, InGameAction.steerRight};

  static const Duration _frameTimeout = Duration(seconds: 20);

  /// Whether this system can do it at all; Android only since version 11.
  bool supported = true;

  Future<void> checkSupport() async => supported = await driver.isSupported();

  bool _busy = false;

  /// What is being carried out, and how often it was pressed again since:
  /// riders press several times quickly to get further.
  InGameAction? _running;
  int _repeats = 0;

  static const _repeatable = {
    InGameAction.junctionNext,
    InGameAction.workoutIntensityUp,
    InGameAction.workoutIntensityDown,
  };
  List<ScreenElement> _elements = const [];
  ScreenElement? _current;
  ScreenFrame? _page;
  Timer? _timeout;

  /// Whether the frame for stepping through a menu is showing.
  bool get menuActive => _current != null;

  /// Between a tap that leads on and the frame on the page it led to.
  bool _turningPage = false;

  /// Whether the rider is stepping through a menu. Also while a page comes in,
  /// when the frame is away for a moment.
  bool get inMenu => menuActive || _turningPage;

  /// Whether a ride was on screen at the last look, moments ago.
  bool get rideJustSeen {
    final seen = _rideSeen;
    return seen != null && DateTime.now().difference(seen) < const Duration(seconds: 10);
  }

  bool handles(InGameAction? action) =>
      isForRide(action) ||
      action == InGameAction.menu ||
      menuActions.contains(action) && (menuActive || !steering.contains(action));

  DateTime? _rideSeen;

  /// Shows the frame when a menu page is open, for a D-pad press that went on
  /// as steering. A ride just seen is not looked at again, so steering costs
  /// nothing there.
  Future<void> showMenuFrame() async {
    if (_busy || menuActive || rideJustSeen) return;
    _busy = true;
    try {
      if (await _read(await driver.capture()) && _elements.isNotEmpty) await _moveTo(_start());
    } finally {
      _busy = false;
    }
  }

  Future<ScreenOutcome> perform(InGameAction action, {int? value}) async {
    if (!handles(action)) return ScreenOutcome.notHandled;
    if (_busy) {
      if (action == _running && _repeatable.contains(action)) _repeats++;
      return ScreenOutcome.busy;
    }
    _busy = true;
    _running = action;
    _repeats = 0;
    try {
      return await _perform(action, value: value);
    } catch (_) {
      await _hideFrame();
      rethrow;
    } finally {
      _busy = false;
      _running = null;
    }
  }

  Future<ScreenOutcome> _perform(InGameAction action, {int? value}) async {
    if (action == InGameAction.junctionNext) return _nextTurn();

    if (menuActive && menuActions.contains(action)) return _menu(action, null);

    final frame = await driver.capture();
    final hud = RideHud.find(frame);
    if (hud == null) {
      // MyWhoosh's menu is open already, or it runs elsewhere.
      if (action == InGameAction.menu) return ScreenOutcome.notHandled;
      return menuActions.contains(action) ? _menu(action, frame) : ScreenOutcome.noRide;
    }
    _rideSeen = DateTime.now();
    return switch (action) {
      InGameAction.workoutIntensityUp => _adjustIntensity(hud, up: true),
      InGameAction.workoutIntensityDown => _adjustIntensity(hud, up: false),
      InGameAction.ergToggle => _pressExtra(hud, _toggleErg),
      InGameAction.uturn => _pressExtra(hud, (hud) => _tapAt(hud, hud.uTurnButton)),
      InGameAction.skipInterval => _pressExtra(hud, (hud) => _tapAt(hud, hud.skipButton)),
      InGameAction.pause => _pressExtra(hud, (hud) => _tapAt(hud, hud.pauseButton)),
      InGameAction.emote => _playEmote(hud, value),
      InGameAction.menu => _openMenu(hud),
      _ => ScreenOutcome.notHandled,
    };
  }

  /// Presses the blue Menu button of the ride, and frames the page it opens.
  Future<ScreenOutcome> _openMenu(RideHud hud) async {
    final page = await _turnPage(hud.frame.toScreen(hud.menuButton.center));
    return RideHud.find(page) == null ? ScreenOutcome.done : ScreenOutcome.noReaction;
  }

  /// Moves on to the next way of the junction, from left to right and round
  /// again.
  Future<ScreenOutcome> _nextTurn() async {
    await _hideFrame();
    var frame = await driver.capture();
    var scale = RideHud.find(frame)?.scale;
    var options = JunctionFinder.find(frame, scale: scale);
    if (options.length < 2) return ScreenOutcome.noJunction;

    do {
      final steps = 1 + _repeats;
      _repeats = 0;
      final target = options[(options.indexWhere((o) => o.selected) + steps) % options.length].direction;
      var chosen = false;
      for (var attempt = 0; attempt < 2 && !chosen; attempt++) {
        final option = options.where((o) => o.direction == target).firstOrNull;
        if (option == null || option.selected) break;
        await driver.tap(frame.toScreen(option.center));
        await Future<void>.delayed(settle);
        frame = await driver.capture();
        scale = RideHud.find(frame)?.scale ?? scale;
        options = JunctionFinder.find(frame, scale: scale);
        // Gone means the junction was passed in the meantime.
        if (options.length < 2) return ScreenOutcome.done;
        chosen = options.any((o) => o.direction == target && o.selected);
      }
      if (!options.any((o) => o.direction == target && o.selected)) return ScreenOutcome.noReaction;
    } while (_repeats > 0);
    return ScreenOutcome.done;
  }

  /// The intensity of a workout, or else the power or heart rate target of a
  /// ride without one. Once only, never again when nothing seems to happen: a
  /// second tap could change it twice.
  Future<ScreenOutcome> _adjustIntensity(RideHud first, {required bool up}) async {
    RideHud? hud = first;
    do {
      hud = await _intensityStep(hud!, up: up);
      if (hud == null) {
        return first.intensity == null && first.target == null ? ScreenOutcome.noWorkout : ScreenOutcome.noReaction;
      }
    } while (_repeats-- > 0);
    return ScreenOutcome.done;
  }

  Future<RideHud?> _intensityStep(RideHud hud, {required bool up}) async {
    final workout = hud.intensity != null;
    final bar = hud.intensity ?? hud.target;
    if (bar == null) return null;
    final before = hud.textIn(bar);
    final height = hud.frame.height;
    await driver.tap(hud.frame.toScreen((up ? bar.up : bar.down).center));
    // A new target takes longer to show than a new intensity.
    return _waitFor(looks: workout ? 4 : 8, (hud) {
      // A window of another size has the bar elsewhere.
      if ((workout ? hud.intensity : hud.target) == null || hud.frame.height != height) return false;
      final now = hud.textIn(bar);
      var different = 0;
      for (var i = 0; i < now.length; i++) {
        if (now[i] != before[i]) different++;
      }
      // The target is written larger, and a little scenery shines through.
      return different >= (workout ? 4 : 16);
    });
  }

  /// Runs [press] with the extra buttons open, and leaves them as they were.
  Future<ScreenOutcome> _pressExtra(RideHud hud, Future<ScreenOutcome> Function(RideHud hud) press) async {
    final opened = !hud.moreOpen;
    if (opened) {
      RideHud? open;
      for (var attempt = 0; attempt < 2 && open == null; attempt++) {
        await driver.tap(hud.frame.toScreen(hud.moreButton));
        open = await _waitFor((hud) => hud.moreOpen);
      }
      if (open == null) return ScreenOutcome.noReaction;
      // The buttons slide in.
      await Future<void>.delayed(settle);
      hud = RideHud.find(await driver.capture()) ?? open;
    }
    final outcome = await press(hud);
    if (opened) {
      await Future<void>.delayed(settle);
      final now = RideHud.find(await driver.capture());
      if (now != null && now.moreOpen) await driver.tap(now.frame.toScreen(now.moreButton));
    }
    return outcome;
  }

  Future<ScreenOutcome> _toggleErg(RideHud hud) async {
    final was = hud.ergOn;
    if (was == null) return ScreenOutcome.noWorkout;
    for (var attempt = 0; attempt < 2; attempt++) {
      await driver.tap(hud.frame.toScreen(was ? hud.ergOffButton : hud.ergOnButton));
      if (await _waitFor((hud) => hud.ergOn == !was) != null) return ScreenOutcome.done;
    }
    return ScreenOutcome.noReaction;
  }

  DateTime? _emotePicked;

  Future<ScreenOutcome> _playEmote(RideHud hud, int? value) async {
    if (value == null || value < 1 || value > RideHud.emoteCount) return ScreenOutcome.notHandled;
    // The wheel stays a moment after picking, and takes nothing then.
    final picked = _emotePicked;
    if (picked != null && DateTime.now().difference(picked) < const Duration(seconds: 2)) return ScreenOutcome.busy;
    RideHud? open = hud.emoteWheelOpen ? hud : null;
    // The smiley does nothing while an emote plays.
    for (var attempt = 0; attempt < 2 && open == null; attempt++) {
      await driver.tap(hud.frame.toScreen(hud.emoteButton));
      open = await _waitFor((hud) => hud.emoteWheelOpen);
    }
    if (open == null) return ScreenOutcome.noReaction;
    await driver.tap(open.frame.toScreen(open.emotePoint(value)));
    _emotePicked = DateTime.now();
    return ScreenOutcome.done;
  }

  Future<ScreenOutcome> _tapAt(RideHud hud, Offset? point) async {
    if (point == null) return ScreenOutcome.noWorkout;
    await driver.tap(hud.frame.toScreen(point));
    return ScreenOutcome.done;
  }

  Future<RideHud?> _waitFor(bool Function(RideHud hud) condition, {int looks = 4}) async {
    for (var look = 0; look < looks; look++) {
      await Future<void>.delayed(settle);
      final hud = RideHud.find(await driver.capture());
      if (hud != null && condition(hud)) return hud;
    }
    return null;
  }

  // --- Menus -----------------------------------------------------------------

  Future<ScreenOutcome> _menu(InGameAction action, ScreenFrame? frame) async {
    final starting = !menuActive;
    if (action == InGameAction.back) return _goBack(frame);

    if (action == InGameAction.select && !starting) {
      final page = _page!, current = _current!;
      final now = await driver.capture();
      // The frame may have timed out while the picture was taken.
      if (_current != current) return ScreenOutcome.notHandled;
      if (!_unchanged(page, now, current.rect)) {
        // Something else is there by now: show that first, don't press it.
        await _hideFrame();
        if (!await _read(now)) return ScreenOutcome.notHandled;
        if (_elements.isEmpty) return ScreenOutcome.nothingToSelect;
        await _moveTo(_start());
        return ScreenOutcome.done;
      }
      await _turnPage(now.toScreen(current.tap));
      return ScreenOutcome.done;
    }

    // The page may have changed by itself, or been scrolled, since.
    final before = _current?.rect;
    if (!await _read(frame ?? await driver.capture())) {
      await _hideFrame();
      return ScreenOutcome.notHandled;
    }
    if (_elements.isEmpty) {
      await _hideFrame();
      return ScreenOutcome.nothingToSelect;
    }
    final here = before == null ? null : _closest(before);
    final move = _moves[action];
    // The first press only shows the frame, so the rider sees where it starts.
    final next = here == null
        ? _start()
        : move == null
        ? here
        : ElementFinder.next(_elements, here.rect, dx: move.$1, dy: move.$2) ?? here;
    await _moveTo(next);
    return ScreenOutcome.done;
  }

  Future<ScreenOutcome> _goBack(ScreenFrame? frame) async {
    if (!await _read(frame ?? await driver.capture())) {
      await _hideFrame();
      return ScreenOutcome.notHandled;
    }
    final target = _backButton();
    if (target == null) {
      if (_elements.isNotEmpty && !menuActive) await _moveTo(_start());
      return ScreenOutcome.noBackButton;
    }
    final before = _page!;
    return _alike(before, await _turnPage(before.toScreen(target.tap)), within: _idle)
        ? ScreenOutcome.noReaction
        : ScreenOutcome.done;
  }

  /// Takes in the menu page on [frame]. False when a ride is on screen.
  Future<bool> _read(ScreenFrame frame) async {
    if (RideHud.find(frame) != null) {
      _rideSeen = DateTime.now();
      return false;
    }
    _page = frame;
    final reward = RewardScreen.find(frame);
    _elements = reward == null ? await findElements(frame) : [reward];
    return true;
  }

  @visibleForTesting
  Future<List<ScreenElement>> Function(ScreenFrame frame) findElements = (frame) => compute(ElementFinder.find, frame);

  Future<ScreenFrame> _turnPage(Offset target) async {
    _turningPage = true;
    try {
      await _hideFrame();
      await driver.tap(target);
      return await _showPage();
    } finally {
      _turningPage = false;
    }
  }

  Future<ScreenFrame> _showPage() async {
    await Future<void>.delayed(pageChange);
    var page = await driver.capture();
    // Pages slide in; wait until this one stands still.
    for (var look = 0; look < 5; look++) {
      await Future<void>.delayed(settle);
      final now = await driver.capture();
      final still = _alike(page, now);
      page = now;
      if (still) break;
    }
    if (await _read(page) && _elements.isNotEmpty) await _moveTo(_start());
    return page;
  }

  /// Whether what is inside [rect] still looks the same, animations aside.
  static bool _unchanged(ScreenFrame a, ScreenFrame b, Rect rect) {
    if (a.width != b.width || a.height != b.height) return false;
    var changed = 0, looked = 0;
    for (var y = rect.top.toInt(); y < rect.bottom; y += 2) {
      for (var x = rect.left.toInt(); x < rect.right; x += 2) {
        if (!a.contains(x, y)) continue;
        looked++;
        if ((a.r(x, y) - b.r(x, y)).abs() > 40 ||
            (a.g(x, y) - b.g(x, y)).abs() > 40 ||
            (a.b(x, y) - b.b(x, y)).abs() > 40) {
          changed++;
        }
      }
    }
    return changed < looked * 0.3;
  }

  /// How much of a page changes by itself within seconds, as where the rider's
  /// figure is shown. Leaving a page changes far more.
  static const double _idle = 0.08;

  /// The same page, give or take something small that moves on it.
  static bool _alike(ScreenFrame a, ScreenFrame b, {double within = 0.03}) {
    if (a.rgba.length != b.rgba.length) return false;
    var changed = 0, looked = 0;
    for (var i = 0; i + 2 < a.rgba.length; i += 4 * 37) {
      looked++;
      for (var channel = 0; channel < 3; channel++) {
        if ((a.rgba[i + channel] - b.rgba[i + channel]).abs() > 12) {
          changed++;
          break;
        }
      }
    }
    return changed < looked * within;
  }

  Future<void> _moveTo(ScreenElement element) async {
    _current = element;
    _timeout?.cancel();
    _timeout = Timer(_frameTimeout, () {
      unawaited(
        _hideFrame().catchError((Object e, StackTrace s) => recordError(e, s, context: 'ScreenActions.hideFrame')),
      );
    });
    await driver.highlight(_page!.toScreenRect(element.rect));
  }

  Future<void> _hideFrame() async {
    _timeout?.cancel();
    if (_current == null) return;
    _current = null;
    await driver.highlight(null);
  }

  /// Where the frame starts: on the rightmost yellow button, which leads on, else
  /// in what the page is about. That is big and near the middle, the small
  /// buttons sit along the edges.
  ScreenElement _start() {
    final page = _page!;
    final unit = page.width / 1920;
    double weight(ScreenElement e) {
      final size = e.rect.width * e.rect.height / (unit * unit);
      final off = (e.rect.center - Offset(page.width / 2, page.height / 2)).distance / unit;
      return size.clamp(0, 60000) - off * 25 + (_isMainButton(e) ? 1e6 + e.rect.right / unit * 1000 : 0);
    }

    return _elements.reduce((a, b) => weight(a) >= weight(b) ? a : b);
  }

  bool _isMainButton(ScreenElement element) {
    final rect = element.rect;
    final page = _page!;
    // Not a badge or a tile in the same colour.
    if (rect.width < rect.height * 1.8 || rect.height > 110 * page.width / 1920) return false;
    var yellow = 0, looked = 0;
    for (var y = rect.top.toInt(); y < rect.bottom; y += 2) {
      for (var x = rect.left.toInt(); x < rect.right; x += 2) {
        final i = (y * page.width + x) * 4;
        final (r, g, b) = (page.rgba[i], page.rgba[i + 1], page.rgba[i + 2]);
        looked++;
        if (r > 200 && g > 150 && b < 130) yellow++;
      }
    }
    return yellow > looked * 0.6;
  }

  ScreenElement? _closest(Rect rect) {
    ScreenElement? best;
    for (final e in _elements) {
      if (best == null || (e.rect.center - rect.center).distance < (best.rect.center - rect.center).distance) best = e;
    }
    return best;
  }

  /// The way back: the arrow in the top left corner, the round arrow at the
  /// bottom left, or the cross at the top right of a panel.
  ScreenElement? _backButton() {
    final width = _page!.width.toDouble(), height = _page!.height.toDouble();
    // The cross of a dialog, rather than one on the dimmed page behind it.
    ScreenElement? cross;
    var clearest = 0;
    for (final e in _elements) {
      if (e.rect.center.dx < width * 0.8 || e.rect.center.dy > height * 0.35) continue;
      final clear = ElementFinder.cross(_page!, e.rect);
      if (clear <= clearest) continue;
      clearest = clear;
      cross = e;
    }
    if (cross != null) return cross;
    final bare = ElementFinder.bareCross(_page!, Rect.fromLTRB(width * 0.55, 0, width, height * 0.4));
    if (bare != null) return ScreenElement(bare);

    bool square(Rect r) => (r.width - r.height).abs() < r.longestSide * 0.25;
    final corner = _elements.where((e) => e.rect.left < 3 && e.rect.top < 3 && e.rect.width < width * 0.12);
    final bottom = _elements.where(
      (e) => e.rect.left < width * 0.05 && e.rect.top > height * 0.88 && square(e.rect) && e.rect.width < width * 0.06,
    );
    final found = corner.firstOrNull ?? bottom.firstOrNull;
    if (found != null) return found;
    // Pages with a cross have nothing else up there; others have settings.
    final top = _elements.where((e) => e.rect.center.dy < height * 0.08 && e.rect.left > width * 0.5).toList();
    if (top.length == 1 && square(top.single.rect) && top.single.rect.left > width * 0.9) return top.single;
    return null;
  }

  Future<void> dispose() => _hideFrame();
}
