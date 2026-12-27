import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/constants.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_left_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/pages/click_v2_onboarding.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/click_v2_onboarding.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/widgets/click_v2/keep_awake_warning.dart';
import 'package:bike_control/widgets/controller/controller_layout.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart';
import 'package:bike_control/widgets/ui/bk_pill_button.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:bike_control/widgets/unlock_toggle.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

class ZwiftClickV2RightSide extends ZwiftRide {
  ZwiftClickV2RightSide(super.scanResult)
    : super(
        isBeta: false,
        availableButtons: [
          ZwiftButtons.a,
          ZwiftButtons.b,
          ZwiftButtons.y,
          ZwiftButtons.z,
          ZwiftButtons.shiftUpRight,
        ],
      ) {
    if (core.settings.getClickV2PlainButtonsId() != null) claimButtons();
  }

  @override
  bool get startsWithPlainMapping => true;

  /// Lets two right pucks be mapped separately: the first one ever connected
  /// keeps the plain buttons, so its mapping stays as it was; any other gets
  /// buttons that carry its id.
  void claimButtons() {
    final owner = core.settings.getClickV2PlainButtonsId();
    if (owner == null) {
      unawaited(core.settings.setClickV2PlainButtonsId(uniqueId));
      return;
    }
    if (owner == uniqueId) return;
    final own = availableButtons.map((b) => b.copyWith(sourceDeviceId: uniqueId)).toList();
    availableButtons
      ..clear()
      ..addAll(own);
  }

  @override
  String get latestFirmwareVersion => '1.2.0';

  @override
  bool get canVibrate => false;

  /// Held out of the connect queue until the rider has chosen an unlock mode.
  /// Zwift Click V2 behaviour depends entirely on that choice, so connecting
  /// first would hand them a controller that half-works for reasons they have
  /// not been told about yet.
  ///
  /// After the choice, this side connects in every mode: Zwift never locked
  /// it. That includes the left-puck restart mode — this side's handshake no
  /// longer touches the left puck's reset timer, so both can run together.
  ///
  /// This also keeps ClickV2Onboarding's _connectPending from picking it up
  /// before the choice: connectDevice still runs, but [connect] below is a
  /// no-op while false.
  @override
  bool get shouldAutoConnect => !ClickV2Onboarding.isPending;

  /// The same single unlock-mode choice as the left puck — see
  /// [ZwiftClickV2.setupNeed]. This puck is never locked itself.
  @override
  DeviceSetupNeed? get setupNeed => ClickV2Onboarding.isPending ? DeviceSetupNeed.setup : super.setupNeed;

  @override
  String get setupPromptKey => ClickV2Onboarding.setupPromptKey;

  @override
  Future<void> openSetup(BuildContext context) async {
    if (ClickV2Onboarding.isPending) {
      await context.push(const ClickV2OnboardingPage());
      return;
    }
    await super.openSetup(context);
  }

  @override
  Future<void> connect() async {
    // Mirrors ProxyDevice: stay listed and keep the queue's listener wiring,
    // but open no transport and run no handshake while onboarding is pending.
    if (!shouldAutoConnect) return;
    claimButtons();
    await super.connect();
  }

  @override
  List<int> get startCommand => ZwiftConstants.RIDE_ON + ZwiftConstants.RESPONSE_START_CLICK_V2;

  @override
  ControllerLayout get controllerLayout => ControllerLayout(
    aspectRatio: 215 / 252.9,
    shape: ContourShape.pill,
    svgAsset: 'assets/contours/zwift_click_v2_right_side.svg',
    positions: {
      // Right puck — face-button diamond. Per the physical device: Y top,
      // Z left, A right, B bottom. Plus (shift-up-right) sits under B.
      ZwiftButtons.y: const Offset(0.500, 0.25),
      ZwiftButtons.z: const Offset(0.252, 0.44),
      ZwiftButtons.a: const Offset(0.723, 0.44),
      ZwiftButtons.b: const Offset(0.500, 0.62),
      ZwiftButtons.shiftUpRight: const Offset(0.500, 0.87),
    },
  );

  @override
  String toString() {
    return "Zwift Click V2 (right)";
  }

  /// See [ZwiftClickV2LeftSide.defaultDisplayName]. This side doesn't extend
  /// [ZwiftClickV2], so the unsuffixed name is spelled out rather than taken
  /// from `super.toString()` (which would yield the advertised BLE name).
  @override
  String defaultDisplayName(BuildContext context) =>
      context.i18n.deviceSideRight(screenshotControllerNamesAnonymised ? 'Controller' : 'Zwift Click V2');

  @override
  List<ControllerButton> processClickNotification(Uint8List message) => [
    for (final pressed in super.processClickNotification(message))
      availableButtons.firstWhere((b) => b.name == pressed.name, orElse: () => pressed),
  ];

  /// What the buttons do in MyWhoosh's menus while this puck is used on its
  /// own: the four round ones move the frame, ＋ selects, or goes back when
  /// held. See [_takesMenuPress].
  static final Map<String, InGameAction> _menuMoves = {
    ZwiftButtons.y.name: InGameAction.up,
    ZwiftButtons.b.name: InGameAction.down,
    ZwiftButtons.z.name: InGameAction.navigateLeft,
    ZwiftButtons.a.name: InGameAction.navigateRight,
  };

  static const Duration _menuBackDelay = Duration(milliseconds: 550);

  _MenuPress? _menuPress;

  /// Whether [button] goes to MyWhoosh's menu first. Shifting never opens the
  /// menu frame, nor waits for a look at the screen: a button that shifts only
  /// joins in once the frame is there.
  bool _takesMenuPress(ControllerButton button) {
    if (!core.logic.screenActionsEnabled || core.appSwitcher.away || BaseDevice.inputInterceptor != null) return false;
    // The left side has the D-pad.
    if (core.connection.devices.whereType<ZwiftClickV2LeftSide>().any((d) => d.isConnected)) return false;
    if (!IAPManager.instance.canExecuteCommand) return false;
    if (core.screenActions.inMenu) {
      return button.name == ZwiftButtons.shiftUpRight.name || _menuMoves[button.name] != null;
    }
    if (_menuMoves[button.name] == null || core.screenActions.rideJustSeen) return false;
    final mapped = [
      for (final trigger in ButtonTrigger.values)
        core.actionHandler.supportedApp?.keymap.getKeyPair(button, trigger: trigger)?.inGameAction,
    ];
    return !mapped.any(
      (a) => a == InGameAction.shiftUp || a == InGameAction.shiftDown || ScreenActions.steering.contains(a),
    );
  }

  @override
  Future<void> handleButtonsClicked(List<ControllerButton>? buttonsClicked, {bool longPress = false}) async {
    if (buttonsClicked == null || longPress) {
      return super.handleButtonsClicked(buttonsClicked, longPress: longPress);
    }
    final button = buttonsClicked.length == 1 ? buttonsClicked.single : null;
    final held = _menuPress;
    if (held != null) {
      // The puck repeats its messages while a button is down.
      if (button == held.button) return;
      _menuPress = null;
      held.released = true;
      if (held.backTimer?.isActive ?? false) {
        held.backTimer!.cancel();
        await _performMenuPress(held, InGameAction.select);
      }
      if (buttonsClicked.isEmpty) return;
    }
    if (button == null || !_takesMenuPress(button)) return super.handleButtonsClicked(buttonsClicked);

    final press = _menuPress = _MenuPress(button);
    actionStreamInternal.add(ButtonNotification(buttonsClicked: buttonsClicked, device: this));
    final move = _menuMoves[button.name];
    if (move != null) {
      await _performMenuPress(press, move);
    } else {
      press.backTimer = Timer(_menuBackDelay, () => unawaited(_performMenuPress(press, InGameAction.back)));
    }
  }

  /// Without a menu on the screen the press does what it is set to.
  Future<void> _performMenuPress(_MenuPress press, InGameAction action) async {
    ActionResult? result;
    try {
      result = await core.actionHandler.performMenuAction(action, press.button);
    } catch (e, s) {
      recordError(e, s, context: 'ZwiftClickV2RightSide.menuPress');
    }
    if (result != null) {
      if (result.message.isNotEmpty) actionStreamInternal.add(ActionNotification(result));
      return;
    }
    if (identical(_menuPress, press)) _menuPress = null;
    await super.handleButtonsClicked([press.button]);
    if (press.released) await super.handleButtonsClicked(const []);
  }

  @override
  Future<void> setupHandshake() async {
    await sendCommandBuffer(Uint8List.fromList(startCommand));
    ClickLogic.setupHandshake(services!, device.deviceId, isRight: true);
    try {
      repairRightSideShiftingKeymap();
    } catch (e, stack) {
      recordError(e, stack, context: 'ZwiftClickV2RightSide.repairRightSideShiftingKeymap');
    }
    try {
      followActiveApp();
    } catch (e, stack) {
      recordError(e, stack, context: 'ZwiftClickV2RightSide.followActiveApp');
    }
  }

  @override
  Future<void> disconnect() async {
    // Drops this puck's handle only: another right puck stays awake. With the
    // last one, the "connect the left side" prompt goes too.
    ClickLogic.forgetKeepAwake(device.deviceId);
    _menuPress?.backTimer?.cancel();
    _menuPress = null;
    await super.disconnect();
  }

  @override
  List<Widget> showAdditionalInformation(BuildContext context) {
    // Connected, not merely discovered: right-side-only mode holds the left
    // side back rather than forgetting it, so it stays in the device list.
    // Offering to drop a puck that is already out would just be confusing.
    final hasLiveLeftSide = core.connection.devices.whereType<ZwiftClickV2LeftSide>().any((d) => d.isConnected);
    return [
      // The unlock mode is one setting covering both pucks, so the way back
      // into the explainer belongs on either card — a rider looking at the
      // right side shouldn't have to find the left one to change it.
      const UnlockToggle.rightSide(),
      if (isConnected && !screenshotMode) const ClickV2KeepAwakeWarning(),
      // Not with Zwift or Rouvy: they unlock the left side, so both work.
      if (hasLiveLeftSide && !ClickV2Onboarding.trainerAppUnlocks) ...[
        const BkGroupedDivider(indent: 0),
        Text(context.i18n.unlock_useRightSideOnlyDescription).small,
        BkPillButton.secondary(
          onPressed: () => _useRightSideOnly(context),
          child: Text(context.i18n.unlock_useRightSideOnly, textAlign: TextAlign.center),
        ),
      ],
    ];
  }

  /// Switches to a "right side only" setup: the left controller (which needs
  /// unlocking / restarts) is dropped and the right side covers gear shifting
  /// on its own — ＋ still shifts up, B takes over shifting down.
  ///
  /// Delegates to [ClickV2Onboarding.chooseRightSideOnly] so this shortcut and
  /// the explainer's own option leave the app in exactly the same state — the
  /// left side held back by the setting rather than pushed onto the ignored
  /// devices list, which is what makes "Set up again" able to undo it.
  Future<void> _useRightSideOnly(BuildContext context) async {
    // Read localised text before the awaits below remove this card.
    final confirmation = context.i18n.unlock_rightSideOnlyConfigured;
    await ClickV2Onboarding.chooseRightSideOnly();
    buildToast(title: confirmation);
  }

  /// Remaps the active trainer-app keymap so the right side alone can shift in
  /// both directions: ＋ (shiftUpRight) shifts up, B shifts down. B loses its
  /// default "back"/Escape binding so it becomes a dedicated down-shift.
  ///
  /// Built-in app keymaps are code-defined templates that reset to their
  /// defaults on restart, and [Settings.setKeyMap] only persists key pairs for
  /// custom profiles. So, mirroring the button editor, a built-in profile is
  /// first forked into a custom copy (`"App (Copy)"`) which the remap then edits
  /// and persists — otherwise the change would be lost on the next launch.
  /// Static because [ClickV2Onboarding] applies this at the moment the rider
  /// picks right-side-only, which is before any Click V2 has connected — there
  /// is no instance to hang it off yet. It never touched instance state.
  static void configureRightSideShiftingKeymap() {
    final app = core.actionHandler.supportedApp;
    if (app == null) return;
    // The fork below keeps only the buttons of connected controllers, so with
    // just this puck connected it holds no shift-down binding to copy from —
    // remember the built-in template it came from.
    final template = app is CustomApp ? _templateOf(app) : app;

    if (app is! CustomApp) {
      KeymapManager().duplicateSync(app.name, '${app.name} (Copy)');
    }

    final keymap = core.actionHandler.supportedApp?.keymap;
    if (keymap == null) return;

    // The plain buttons, and those of any further right puck.
    final ids = <String?>{
      null,
      for (final d in [...core.connection.devices, ...core.connection.offlineControllers])
        if (d is ZwiftClickV2RightSide) d.availableButtons.first.sourceDeviceId,
    };
    for (final id in ids) {
      keymap
              .getOrCreateKeyPair(
                ZwiftButtons.shiftUpRight.copyWith(sourceDeviceId: id),
                trigger: ButtonTrigger.singleClick,
              )
              .inGameAction =
          InGameAction.shiftUp;

      final shiftDown = keymap.getOrCreateKeyPair(
        ZwiftButtons.b.copyWith(sourceDeviceId: id),
        trigger: ButtonTrigger.singleClick,
      );
      shiftDown.inGameAction = InGameAction.shiftDown;
      _copyShiftDownFallback([keymap, ?template?.keymap], into: shiftDown);
    }

    keymap.signalUpdate();

    final activeApp = core.actionHandler.supportedApp;
    if (activeApp != null) {
      core.settings.setKeyMap(activeApp);
    }
  }

  /// Fixes keymaps saved by the earlier remap, which cleared B's key outright.
  /// That left B a trainer-app-only action, so a rider whose only route to the
  /// trainer app is the Local (keyboard) method got "… is not connected" on
  /// every down-shift while ＋ kept working. Runs when the right side connects.
  static void repairRightSideShiftingKeymap() {
    if (!core.settings.getClickV2RightSideOnly()) return;
    final app = core.actionHandler.supportedApp;
    if (app == null) return;
    final b = app.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick);
    if (b == null || b.inGameAction != InGameAction.shiftDown || !b.isTrainerAppActionOnly) return;
    final template = app is CustomApp ? _templateOf(app) : null;
    if (!_copyShiftDownFallback([app.keymap, ?template?.keymap], into: b)) return;
    app.keymap.signalUpdate();
    core.settings.setKeyMap(app);
  }

  /// Carries right-side-only over to the app the rider uses now. The remap is
  /// applied once, to the app active when right-side-only was chosen; picking
  /// another trainer app with its own buttons later brought back that app's
  /// built-in map, where B is Back, so the right side could shift up only.
  /// Runs after a trainer app or keymap is picked and when the right side
  /// connects.
  ///
  /// Only built-in maps are changed: a custom profile is the rider's own. An
  /// earlier copy of this app (e.g. "MyWhoosh (Copy)" when switching back) is
  /// reused rather than overwritten, so edits made to it stay.
  static void followActiveApp() {
    if (!core.settings.getClickV2RightSideOnly()) return;
    final app = core.actionHandler.supportedApp;
    if (app == null || app is CustomApp) return;
    if (app.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick)?.inGameAction ==
        InGameAction.shiftDown) {
      return;
    }

    final copyName = '${app.name} (Copy)';
    final saved = core.settings.getCustomAppKeymap(copyName);
    if (saved != null && core.settings.getCustomKeymapOrigin(copyName) == app.name) {
      final copy = CustomApp(profileName: copyName)..decodeKeymap(saved);
      core.actionHandler.init(copy);
      final b = copy.keymap.getKeyPair(ZwiftButtons.b, trigger: ButtonTrigger.singleClick);
      if (b?.inGameAction == InGameAction.shiftDown) {
        core.settings.setKeyMap(copy);
        return;
      }
    }
    configureRightSideShiftingKeymap();
  }

  /// The built-in app a custom profile was forked from, e.g. MyWhoosh for
  /// "MyWhoosh (Copy)".
  static SupportedApp? _templateOf(CustomApp app) {
    final origin = core.settings.getCustomKeymapOrigin(app.name);
    if (origin == null) return null;
    return SupportedApp.supportedApps.where((a) => a is! CustomApp && a.name == origin).firstOrNull;
  }

  /// Gives B the keyboard/touch binding the app already uses for shifting
  /// down (MyWhoosh: I), so the press still lands when the trainer app is only
  /// reached via the Local method. B's own old binding (e.g. Escape) is
  /// dropped either way. [keymaps] are searched in order. Returns whether a
  /// binding was found.
  static bool _copyShiftDownFallback(List<Keymap> keymaps, {required KeyPair into}) {
    final source = keymaps
        .expand((k) => k.keyPairs)
        .where(
          (k) =>
              !identical(k, into) &&
              k.inGameAction == InGameAction.shiftDown &&
              (k.physicalKey != null || k.logicalKey != null || k.touchPosition != Offset.zero),
        )
        .firstOrNull;
    into.physicalKey = source?.physicalKey;
    into.logicalKey = source?.logicalKey;
    into.modifiers = source == null ? [] : List.of(source.modifiers);
    if (source != null) into.touchPosition = source.touchPosition;
    return source != null;
  }
}

/// A button held down since it went to MyWhoosh's menu.
class _MenuPress {
  final ControllerButton button;
  Timer? backTimer;
  bool released = false;

  _MenuPress(this.button);
}
