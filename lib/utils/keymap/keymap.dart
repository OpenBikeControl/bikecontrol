import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:accessibility/accessibility.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/services/screen_actions/screen_actions.dart';
import 'package:bike_control/utils/actions/android.dart';
import 'package:bike_control/utils/ble_device_ids.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../bluetooth/devices/base_device.dart';
import '../../bluetooth/devices/zwift/constants.dart';
import '../../bluetooth/devices/elite/elite_square.dart';
import '../actions/base_actions.dart';
import 'apps/bike_control.dart';
import 'apps/custom_app.dart';
import 'apps/my_whoosh.dart';
import 'apps/supported_app.dart';
import 'my_whoosh_emotes.dart';

enum AndroidSystemAction {
  back('Back', LucideIcons.chevronLeft, GlobalAction.back),
  dpadCenter('Select', LucideIcons.circleDot, GlobalAction.dpadCenter),
  down('Arrow Down', LucideIcons.arrowDown, GlobalAction.down),
  right('Arrow Right', LucideIcons.arrowRight, GlobalAction.right),
  up('Arrow Up', LucideIcons.arrowUp, GlobalAction.up),
  left('Arrow Left', LucideIcons.arrowLeft, GlobalAction.left),
  home('Home', LucideIcons.house, GlobalAction.home),
  recents('Recents', LucideIcons.layoutGrid, GlobalAction.recents),
  assistant('Open Assistant', LucideIcons.sparkles, null);

  final String title;
  final IconData icon;
  final GlobalAction? globalAction;

  const AndroidSystemAction(this.title, this.icon, this.globalAction);
}

class Keymap {
  static Keymap custom = Keymap(keyPairs: []);

  List<KeyPair> keyPairs;

  /// A rider's own keymap, saved to and reloaded from settings.
  final bool isCustom;

  Keymap({required this.keyPairs, this.isCustom = false});

  final StreamController<void> _updateStream = StreamController<void>.broadcast();
  Stream<void> get updateStream => _updateStream.stream;

  @override
  String toString() {
    return keyPairs.joinToString(
      separator: ('\n---------\n'),
      transform: (k) =>
          '''Button: ${k.buttons.joinToString(transform: (e) => e.name)}\nTrigger: ${k.trigger.title}\nKeyboard key: ${k.logicalKey?.keyLabel ?? 'Not assigned'}\nAction: ${k.buttons.firstOrNull?.action}${k.touchPosition != Offset.zero ? '\nTouch Position: ${k.touchPosition.toString()}' : ''}''',
    );
  }

  PhysicalKeyboardKey? getPhysicalKey(ControllerButton action) {
    // get the key pair by in game action
    return getKeyPair(action, trigger: ButtonTrigger.singleClick)?.physicalKey;
  }

  List<KeyPair> getKeyPairs(ControllerButton action) {
    return keyPairs.where((element) => element.buttons.contains(action)).toList();
  }

  KeyPair? getKeyPair(ControllerButton action, {ButtonTrigger? trigger}) {
    final pairs = getKeyPairs(action);
    if (trigger != null) {
      return pairs.firstOrNullWhere((element) => element.trigger == trigger);
    }
    return pairs.firstOrNullWhere((element) => element.trigger == ButtonTrigger.singleClick) ?? pairs.firstOrNull;
  }

  KeyPair? findSimilarKeyPair(ControllerButton button, {ButtonTrigger? trigger}) {
    final existing = getKeyPair(button, trigger: trigger);
    if (existing != null) {
      return existing;
    }
    final pairs = keyPairs.where((element) => element.buttons.any((b) => b.action == button.action)).toList();
    if (trigger != null) {
      return pairs.firstOrNullWhere((element) => element.trigger == trigger);
    }
    return pairs.firstOrNullWhere((element) => element.trigger == ButtonTrigger.singleClick) ?? pairs.firstOrNull;
  }

  KeyPair getOrCreateKeyPair(ControllerButton button, {required ButtonTrigger trigger}) {
    final existing = getKeyPair(button, trigger: trigger);
    if (existing != null) {
      if (existing.buttons.length > 1) {
        existing.buttons.remove(button);
        final keyPair = existing.forButtons([button]);
        addKeyPair(keyPair);
        return keyPair;
      }
      return existing;
    }

    final keyPair = KeyPair(
      touchPosition: Offset.zero,
      buttons: [button],
      physicalKey: null,
      logicalKey: null,
      trigger: trigger,
    );
    addKeyPair(keyPair);
    return keyPair;
  }

  bool hasAnyMappedAction(ControllerButton button) {
    return getKeyPairs(button).any((keyPair) => !keyPair.hasNoAction);
  }

  void reset() {
    for (final keyPair in keyPairs) {
      _resetKeyPair(keyPair);
    }
    _updateStream.add(null);
  }

  void resetForDevice(BaseDevice device, {required SupportedApp? template}) {
    final buttons = device.availableButtons.toSet();
    // Saved profiles identify buttons by name and source. Drop stale copies
    // too, or they can reappear when the profile is decoded again.
    final ids = {for (final b in buttons) (b.name, b.sourceDeviceId)};
    bool belongsToDevice(ControllerButton button) =>
        isCustom ? ids.contains((button.name, button.sourceDeviceId)) : buttons.contains(button);

    final restored = <KeyPair>[];
    for (final pair in keyPairs) {
      final remaining = pair.buttons.where((b) => !belongsToDevice(b)).toList();
      if (remaining.isEmpty) continue;
      restored.add(remaining.length == pair.buttons.length ? pair : pair.forButtons(remaining));
    }
    final offered = template?.offeredInGameActions;
    for (final button in buttons) {
      final defaults = switch (template?.keymap.getKeyPairs(button)) {
        [] when device.startsWithPlainMapping => template!.keymap.getKeyPairs(button.copyWith(sourceDeviceId: null)),
        final pairs => pairs,
      };
      if (defaults == null || defaults.isEmpty) {
        restored.add(_defaultKeyPair(button, offered, template?.keymap));
      } else {
        restored.addAll(defaults.map((pair) => pair.forButtons([button])));
      }
    }
    keyPairs = restored;
    signalUpdate();
  }

  void _resetKeyPair(KeyPair keyPair) {
    keyPair.physicalKey = null;
    keyPair.logicalKey = null;
    keyPair.touchPosition = Offset.zero;
    keyPair.trigger = ButtonTrigger.singleClick;
    keyPair.inGameAction = null;
    keyPair.inGameActionValue = null;
    keyPair.androidAction = null;
    keyPair.androidIntentAction = null;
    keyPair.command = null;
    keyPair.screenshotPath = null;
  }

  void addKeyPair(KeyPair keyPair) {
    keyPairs.add(keyPair);
    _updateStream.add(null);

    if (core.actionHandler.supportedApp is CustomApp) {
      core.settings.setKeyMap(core.actionHandler.supportedApp!);
    }
  }

  ControllerButton getOrAddButton(String name, ControllerButton button) {
    final allButtons = keyPairs.expand((kp) => kp.buttons).toSet().toList();
    if (allButtons.none((b) => b.name == name)) {
      addKeyPair(
        KeyPair(
          touchPosition: Offset.zero,
          buttons: [button],
          physicalKey: null,
          logicalKey: null,
          inGameAction: button.action,
          trigger: button.action?.isLongPress == true ? ButtonTrigger.longPress : ButtonTrigger.singleClick,
        ),
      );
      return button;
    } else {
      final found = allButtons.firstWhere((b) => b.name == name);
      return found.copyWith(icon: found.icon ?? button.icon);
    }
  }

  void addNewButtons(List<ControllerButton> availableButtons) {
    // Only buttons the mapping knows nothing about. A button it maps on
    // another trigger alone (the Y on a long press) must not get its own
    // default added as a click — an action the app may not have — nor a
    // second copy of the mapped one.
    final newButtons = availableButtons.filter((button) => getKeyPairs(button).isEmpty).toList();
    if (newButtons.isEmpty) return;
    final trainer = core.settings.getTrainerApp();
    final offered = trainer?.offeredInGameActions;
    for (final button in newButtons) {
      if (_adoptLegacyMapping(button, offered)) continue;
      if (_copyPlainMapping(button)) continue;
      addKeyPair(_defaultKeyPair(button, offered, trainer?.keymap));
    }
  }

  /// A further controller of a kind whose first one has buttons without a
  /// device id (a second right Click V2) starts with that one's mapping.
  bool _copyPlainMapping(ControllerButton button) {
    if (button.sourceDeviceId == null) return false;
    final connection = core.connection;
    final device = [...connection.devices, ...connection.offlineControllers].firstOrNullWhere(
      (d) => d.uniqueId == button.sourceDeviceId,
    );
    if (device == null || !device.startsWithPlainMapping) return false;
    final pairs = getKeyPairs(button.copyWith(sourceDeviceId: null));
    for (final pair in pairs) {
      addKeyPair(pair.forButtons([button]));
    }
    return pairs.isNotEmpty;
  }

  /// What a start gives a button the mapping knows nothing about: the
  /// trainer app's key or touch for a similar button, and the button's
  /// built-in action only if the app can perform it — left unassigned
  /// otherwise, rather than bound to an action that goes nowhere.
  KeyPair _defaultKeyPair(ControllerButton button, Set<InGameAction>? offered, Keymap? base) {
    final buttonFromBase = base?.findSimilarKeyPair(
      button,
      trigger: ButtonTrigger.singleClick,
    );
    final action = offered == null || offered.contains(button.action) ? button.action : null;
    return KeyPair(
      touchPosition: buttonFromBase?.touchPosition ?? Offset.zero,
      buttons: [button],
      inGameAction: action,
      physicalKey: buttonFromBase?.physicalKey,
      logicalKey: buttonFromBase?.logicalKey,
      trigger:
          buttonFromBase?.trigger ??
          (action?.isLongPress == true ? ButtonTrigger.longPress : ButtonTrigger.singleClick),
      inGameActionValue: buttonFromBase?.inGameActionValue,
      androidAction: buttonFromBase?.androidAction,
      androidIntentAction: buttonFromBase?.androidIntentAction,
      command: buttonFromBase?.command,
      screenshotPath: buttonFromBase?.screenshotPath,
    );
  }

  /// A custom keymap stores a button by name only, so a reloaded mapping can
  /// hold a different controller's button of the same name: decoding picks
  /// the first known button called `leftSteer` (the Elite Sterzo's), not the
  /// KICKR BIKE's. A keymap saved before a button was renamed holds its
  /// mapping under the old name. Either way the rider's mapping is copied
  /// onto [button].
  ///
  /// Renamed: the first saved pair per trigger is the rider's own, later
  /// ones are defaults appended on restarts.
  ///
  /// Same name: older builds couldn't reach those pairs from [button], so
  /// each start appended fresh ones behind them and only those took the
  /// rider's edits — the saved pairs are snapshots, oldest first. The last
  /// pair per trigger is the rider's latest, skipping the button's default a
  /// start appended; the older snapshots are dropped, or they'd come back.
  bool _adoptLegacyMapping(ControllerButton button, Set<InGameAction>? offered) {
    if (!isCustom) return false;
    final savedName = EliteSquareButtons.legacyNames[button.name] ?? button.name;
    final legacyPairs = keyPairs
        .where((kp) => kp.buttons.any((b) => b.name == savedName && b.sourceDeviceId == button.sourceDeviceId))
        .toList();
    final Map<ButtonTrigger, KeyPair> adopted;
    if (savedName != button.name) {
      if (legacyPairs.isEmpty) return false;
      adopted = {for (final kp in legacyPairs.reversed) kp.trigger: kp};
    } else {
      final fallback = _defaultKeyPair(button, offered, core.settings.getTrainerApp()?.keymap);
      adopted = {
        for (final kp in legacyPairs)
          if (!_isAppendedDefault(kp, button, fallback)) kp.trigger: kp,
      };
      if (adopted.isEmpty) return false;
      final kept = Set<KeyPair>.identity()..addAll(adopted.values);
      final dropped = Set<KeyPair>.identity()
        ..addAll(legacyPairs.where((kp) => !kept.contains(kp) && kp.buttons.every((b) => b.name == savedName)));
      keyPairs.removeWhere(dropped.contains);
    }
    for (final trigger in ButtonTrigger.values) {
      final legacy = adopted[trigger];
      if (legacy == null) continue;
      addKeyPair(legacy.forButtons([button]));
    }
    return true;
  }

  /// [pair] is what a start gave [button] by default ([fallback], built the
  /// same way, or with the button's own action where an older build still
  /// offered it), not something the rider picked. A rider who picked that
  /// very assignment looks the same.
  static bool _isAppendedDefault(KeyPair pair, ControllerButton button, KeyPair fallback) =>
      pair.inGameAction != null &&
      (pair.inGameAction == fallback.inGameAction || pair.inGameAction == button.action) &&
      pair.trigger == fallback.trigger &&
      pair.inGameActionValue == fallback.inGameActionValue &&
      pair.physicalKey == fallback.physicalKey &&
      pair.logicalKey == fallback.logicalKey &&
      pair.modifiers.isEmpty &&
      pair.touchPosition == fallback.touchPosition &&
      pair.androidAction == fallback.androidAction &&
      pair.androidIntentAction == fallback.androidIntentAction &&
      pair.command == fallback.command &&
      pair.screenshotPath == fallback.screenshotPath;

  void signalUpdate() {
    _updateStream.add(null);
  }
}

/// Name of a media key for UI and log text. Release builds strip
/// [PhysicalKeyboardKey.toString], so never interpolate the key itself.
String mediaKeyLabel(PhysicalKeyboardKey key) => switch (key) {
  PhysicalKeyboardKey.mediaPlayPause => AppLocalizations.current.playPause,
  PhysicalKeyboardKey.mediaStop => AppLocalizations.current.stop,
  PhysicalKeyboardKey.mediaTrackPrevious => AppLocalizations.current.previous,
  PhysicalKeyboardKey.mediaTrackNext => AppLocalizations.current.next,
  PhysicalKeyboardKey.audioVolumeUp => AppLocalizations.current.volumeUp,
  PhysicalKeyboardKey.audioVolumeDown => AppLocalizations.current.volumeDown,
  _ => 'Unknown (0x${key.usbHidUsage.toRadixString(16)})',
};

class KeyPair {
  static const String intentActionPrefix = 'app.bikecontrol.trigger.';

  final List<ControllerButton> buttons;
  PhysicalKeyboardKey? physicalKey;
  LogicalKeyboardKey? logicalKey;
  List<ModifierKey> modifiers;
  Offset touchPosition;
  ButtonTrigger trigger;
  InGameAction? inGameAction;
  int? inGameActionValue;
  AndroidSystemAction? androidAction;
  String? androidIntentAction;
  String? command;
  String? screenshotPath;

  KeyPair({
    required this.buttons,
    required this.physicalKey,
    required this.logicalKey,
    this.modifiers = const [],
    this.touchPosition = Offset.zero,
    this.trigger = ButtonTrigger.singleClick,
    bool isLongPress = false,
    this.inGameAction,
    this.inGameActionValue,
    this.androidAction,
    this.androidIntentAction,
    this.command,
    this.screenshotPath,
  }) {
    if (isLongPress) {
      this.trigger = ButtonTrigger.longPress;
    }
  }

  KeyPair forButtons(List<ControllerButton> buttons) => KeyPair(
    touchPosition: touchPosition,
    buttons: buttons,
    physicalKey: physicalKey,
    logicalKey: logicalKey,
    modifiers: List.of(modifiers),
    trigger: trigger,
    inGameAction: inGameAction,
    inGameActionValue: inGameActionValue,
    androidAction: androidAction,
    androidIntentAction: androidIntentAction,
    command: command,
    screenshotPath: screenshotPath,
  );

  String? get fullAndroidIntentAction {
    final suffix = androidIntentAction?.trim();
    if (suffix == null || suffix.isEmpty) return null;
    return '$intentActionPrefix$suffix';
  }

  bool get isLongPress => trigger == ButtonTrigger.longPress;

  /// An action that only works while held ([InGameAction.requiresHold]) sits
  /// on a single or double click, where it does next to nothing.
  bool get holdActionOnClick => inGameAction?.requiresHold == true && trigger != ButtonTrigger.longPress;

  bool get doesNotNeedTrainerConnection => inGameAction?.isOutsideTrainerApp == true || androidIntentAction != null;

  set isLongPress(bool value) {
    if (value) {
      trigger = ButtonTrigger.longPress;
    } else if (trigger == ButtonTrigger.longPress) {
      trigger = ButtonTrigger.singleClick;
    }
  }

  /// The choices a Shift Up/Down offers for how many gears one press moves.
  static const List<int> gearsPerPressOptions = [1, 2, 3, 4];

  /// Whether [inGameAction] is a rear shift, the one action whose
  /// [inGameActionValue] is its gears per press.
  bool get isShift => inGameAction == InGameAction.shiftUp || inGameAction == InGameAction.shiftDown;

  /// How many gears one press moves: a Shift Up/Down's stored value (none is
  /// one), kept within [gearsPerPressOptions]; 1 for every other action.
  int get gearsPerPress {
    if (!isShift) return 1;
    return (inGameActionValue ?? 1).clamp(1, gearsPerPressOptions.last);
  }

  bool get isSpecialKey =>
      physicalKey == PhysicalKeyboardKey.mediaPlayPause ||
      physicalKey == PhysicalKeyboardKey.mediaTrackNext ||
      physicalKey == PhysicalKeyboardKey.mediaTrackPrevious ||
      physicalKey == PhysicalKeyboardKey.mediaStop ||
      physicalKey == PhysicalKeyboardKey.audioVolumeUp ||
      physicalKey == PhysicalKeyboardKey.audioVolumeDown;

  IconData? get icon {
    return switch (physicalKey) {
      _ when isSpecialKey && core.actionHandler.supportedModes.contains(SupportedMode.media) => switch (physicalKey) {
        PhysicalKeyboardKey.mediaPlayPause => LucideIcons.play,
        PhysicalKeyboardKey.mediaStop => LucideIcons.square,
        PhysicalKeyboardKey.mediaTrackPrevious => LucideIcons.skipBack,
        PhysicalKeyboardKey.mediaTrackNext => LucideIcons.skipForward,
        PhysicalKeyboardKey.audioVolumeUp => LucideIcons.volume2,
        PhysicalKeyboardKey.audioVolumeDown => LucideIcons.volume1,
        _ => LucideIcons.keyboard,
      },
      //_ when inGameAction != null && core.logic.emulatorEnabled => LucideIcons.link,
      _
          when inGameAction != null &&
              inGameAction!.icon != null &&
              (core.logic.emulatorEnabled ||
                  [
                    InGameAction.headwindHeartRateMode,
                    InGameAction.headwindSpeed,
                    InGameAction.inclineIncrease,
                    InGameAction.inclineDecrease,
                    InGameAction.inclineZero,
                    InGameAction.inclineAutoMode,
                    ...trainerActions,
                  ].contains(inGameAction!)) =>
        inGameAction!.icon,

      _ when screenshotPath != null && screenshotPath!.trim().isNotEmpty => LucideIcons.image,
      _ when command != null && command!.trim().isNotEmpty =>
        Platform.isMacOS || Platform.isIOS ? LucideIcons.rocket : LucideIcons.terminal,
      _
          when androidAction != null &&
              core.logic.showLocalControl &&
              core.settings.getLocalEnabled() &&
              core.actionHandler is AndroidActions =>
        androidAction!.icon,
      _
          when androidIntentAction != null &&
              androidIntentAction!.trim().isNotEmpty &&
              defaultTargetPlatform == TargetPlatform.android =>
        LucideIcons.cast,
      _ when physicalKey != null && core.actionHandler.supportedModes.contains(SupportedMode.keyboard) =>
        LucideIcons.keyboard,
      _
          when touchPosition != Offset.zero &&
              core.logic.showLocalRemoteOptions &&
              core.actionHandler is AndroidActions =>
        LucideIcons.pointer,
      _ when touchPosition != Offset.zero && core.logic.showLocalRemoteOptions => LucideIcons.mouse,
      _ => null,
    };
  }

  bool get hasNoAction =>
      logicalKey == null &&
      physicalKey == null &&
      touchPosition == Offset.zero &&
      inGameAction == null &&
      androidAction == null &&
      (androidIntentAction == null || androidIntentAction!.trim().isEmpty) &&
      (screenshotPath == null || screenshotPath!.trim().isEmpty) &&
      (command == null || command!.trim().isEmpty);

  /// True when the only thing this keypair does is send an in-game action to a
  /// connected trainer app (e.g. a Zwift virtual-shifting gear change) — there
  /// is no keyboard / touch / command / screenshot / Android fallback the host
  /// could perform locally. Such an action does nothing while the trainer app
  /// is disconnected, so the activity log should say so rather than the
  /// misleading "no action assigned" (issue #367).
  ///
  /// `isOutsideTrainerApp` actions (headwind, trainer-control) are excluded:
  /// they target a proxy / accessory and are handled — with their own errors —
  /// before the trainer-app delivery path.
  bool get isTrainerAppActionOnly =>
      inGameAction != null &&
      inGameAction!.isOutsideTrainerApp == false &&
      logicalKey == null &&
      physicalKey == null &&
      touchPosition == Offset.zero &&
      androidAction == null &&
      (androidIntentAction == null || androidIntentAction!.trim().isEmpty) &&
      (screenshotPath == null || screenshotPath!.trim().isEmpty) &&
      (command == null || command!.trim().isEmpty);

  bool get hasActiveAction =>
      screenshotMode ||
      (physicalKey != null && (core.logic.showLocalControl && core.settings.getLocalEnabled()) ||
          (core.logic.showRemote && core.settings.getRemoteKeyboardControlEnabled()) &&
              core.actionHandler.supportedModes.contains(SupportedMode.keyboard)) ||
      (isSpecialKey &&
          core.logic.showLocalControl &&
          core.settings.getLocalEnabled() &&
          core.actionHandler is AndroidActions) ||
      (androidAction != null &&
          core.logic.showLocalControl &&
          core.settings.getLocalEnabled() &&
          core.actionHandler is AndroidActions) ||
      (androidIntentAction != null &&
          androidIntentAction!.trim().isNotEmpty &&
          core.logic.showLocalControl &&
          defaultTargetPlatform == TargetPlatform.android) ||
      (touchPosition != Offset.zero &&
          core.logic.showLocalRemoteOptions &&
          core.actionHandler.supportedModes.contains(SupportedMode.touch)) ||
      _pressedOnScreen ||
      core.logic.isPressedOnScreen(inGameAction) ||
      (inGameAction == InGameAction.switchApp && core.logic.showAppSwitch && core.settings.getLocalEnabled()) ||
      (inGameAction != null && core.logic.showObpActions && core.logic.obpSupportedActions.contains(inGameAction)) ||
      (inGameAction != null &&
          core.logic.showMyWhooshLink &&
          core.settings.getMyWhooshLinkEnabled() &&
          core.whooshLink.supportedActions.contains(inGameAction)) ||
      // The Zwift emulators resolve the selected app's renamed actions (Rouvy's
      // Kudos/Pause) back to the controller action before looking up a button,
      // and the button editor offers the renamed names — so match on the
      // resolved action here too, or an action the editor lists reads as doing
      // nothing.
      (inGameAction != null &&
          core.logic.showZwiftBleEmulator &&
          core.settings.getZwiftBleEmulatorEnabled() &&
          core.zwiftEmulator.supportedActions.contains(resolveControllerAction(inGameAction)) &&
          _appHasControllerAction(inGameAction)) ||
      (inGameAction != null &&
          core.logic.showZwiftMsdnEmulator &&
          core.settings.getZwiftMdnsEmulatorEnabled() &&
          core.zwiftMdnsEmulator.supportedActions.contains(resolveControllerAction(inGameAction)) &&
          _appHasControllerAction(inGameAction)) ||
      (inGameAction != null &&
          [InGameAction.headwindHeartRateMode, InGameAction.headwindSpeed].contains(inGameAction) &&
          (core.connection.accessories.isNotEmpty || kDebugMode)) ||
      (inGameAction != null &&
          [
            InGameAction.inclineIncrease,
            InGameAction.inclineDecrease,
            InGameAction.inclineZero,
            InGameAction.inclineAutoMode,
          ].contains(inGameAction) &&
          (core.connection.inclineDevices.isNotEmpty || kDebugMode)) ||
      (screenshotPath != null && screenshotPath!.trim().isNotEmpty) ||
      (command != null && command!.trim().isNotEmpty);

  static bool _appHasControllerAction(InGameAction? action) =>
      !(core.settings.getTrainerApp()?.unsupportedControllerActions.contains(resolveControllerAction(action)) ?? false);

  /// True when BikeControl itself is the trainer app ("self-hosted") and this
  /// keypair's action is a trainer action BikeControl runs on the connected
  /// trainer directly ([BaseActions.performAction] hands [trainerActions] to
  /// the proxy device) — no other app and no connection method is involved.
  bool get runsInSelfHostedBikeControl =>
      inGameAction != null && trainerActions.contains(inGameAction) && core.settings.getTrainerApp() is BikeControl;

  /// True when this keypair has an action, but no connection method that's
  /// on right now can carry it — so pressing the button does nothing yet.
  bool get waitsForConnectionMethod => !hasNoAction && label == AppLocalizations.current.actionWaitsForConnectionMethod;

  /// True when this keypair has an action that only a connection method could
  /// carry, but the selected app takes no button input at all (FulGaz,
  /// Kinomap, the Wahoo app): there is no method to turn on, so the press does
  /// nothing, and asking the rider to turn one on would send them nowhere.
  bool get doesNothingInTrainerApp =>
      !hasNoAction && _appTakesNoButtonInput && label == AppLocalizations.current.noActionAssigned;

  static bool get _appTakesNoButtonInput => core.settings.getTrainerApp()?.receivesButtonEvents == false;

  /// What this keypair does, for UI and log text. Use this, not string
  /// interpolation of the keypair: release builds can drop [toString]
  /// overrides, which then read "Instance of '…'".
  String get label => _label(coordinates: true);

  @override
  String toString() => label;

  /// [label] without where Local taps on the screen ("X:80, Y:94
  /// (Shift down)" reads "Shift down"): for a list of buttons, where the
  /// rider wants to know what a press does, not where it lands.
  String get actionLabel => _label(coordinates: false);

  bool get _pressedOnScreen =>
      core.logic.isPressedOnScreen(inGameAction) &&
      (ScreenActions.offeredActions.contains(inGameAction) || inGameAction == InGameAction.emote);

  /// The MyWhoosh emote this plays, over a connection or with its key.
  MyWhooshEmote? get myWhooshEmote =>
      inGameAction == InGameAction.emote && core.settings.getTrainerApp() is MyWhoosh
      ? MyWhooshEmote.of(inGameActionValue)
      : null;

  String _label({required bool coordinates}) {
    // Under the selected app's name for it (Rouvy's Up for a stored action bar).
    final actionTitle = displayedControllerAction(inGameAction)?.title;
    final text =
        (inGameAction != null &&
            (core.logic.emulatorEnabled || inGameAction!.isOutsideTrainerApp || runsInSelfHostedBikeControl || _pressedOnScreen))
        ? [
            myWhooshEmote?.label ?? actionTitle!,
            if (inGameActionValue != null && myWhooshEmote == null)
              switch (inGameAction) {
                InGameAction.ergSetTarget => '$inGameActionValue W',
                InGameAction.ergSetTargetPct => '$inGameActionValue %',
                InGameAction.shiftUp || InGameAction.shiftDown => '$gearsPerPress×',
                _ => '$inGameActionValue',
              },
          ].joinToString(separator: ': ')
        : (androidAction != null && core.logic.showLocalControl && core.actionHandler is AndroidActions)
        ? androidAction!.title
        : (androidIntentAction != null &&
              androidIntentAction!.trim().isNotEmpty &&
              defaultTargetPlatform == TargetPlatform.android)
        ? fullAndroidIntentAction!
        : (screenshotPath != null && screenshotPath!.trim().isNotEmpty)
        ? screenshotPath!
        : (command != null && command!.trim().isNotEmpty)
        ? command!
        : (isSpecialKey && core.actionHandler.supportedModes.contains(SupportedMode.media))
        ? mediaKeyLabel(physicalKey!)
        : (physicalKey != null && core.actionHandler.supportedModes.contains(SupportedMode.keyboard))
        ? null
        : (touchPosition != Offset.zero && core.logic.showLocalRemoteOptions)
        ? (!coordinates && inGameAction != null)
              ? actionTitle!
              : 'X:${touchPosition.dx.toInt()}, Y:${touchPosition.dy.toInt()}${inGameAction != null ? ' ($actionTitle)' : ''}'
        : '';
    if (text != null && text.isNotEmpty) {
      return text;
    }
    // Nothing on the button, or an action that nothing turned on can carry
    // yet — two different things for the rider, so two different labels.
    // An app that takes no button input has no method to turn on: the press
    // simply does nothing there.
    final notShown = hasNoAction || _appTakesNoButtonInput
        ? AppLocalizations.current.noActionAssigned
        : AppLocalizations.current.actionWaitsForConnectionMethod;
    final baseKey = logicalKey?.keyLabel ?? text ?? notShown;

    if (physicalKey == null || !core.actionHandler.supportedModes.contains(SupportedMode.keyboard)) {
      return notShown;
    }
    if (modifiers.isEmpty || baseKey == notShown) {
      if (baseKey.trim().isEmpty) {
        return 'Space';
      }
      if (myWhooshEmote case final emote?) return emote.label;
      return baseKey + (inGameAction != null ? ' ($actionTitle)' : '');
    }

    // Format modifiers + key (e.g., "Ctrl+Alt+R")
    final modifierStrings = modifiers.map((m) {
      return switch (m) {
        ModifierKey.shiftModifier => 'Shift',
        ModifierKey.controlModifier => 'Ctrl',
        ModifierKey.altModifier => 'Alt',
        ModifierKey.metaModifier => 'Meta',
        ModifierKey.functionModifier => 'Fn',
        _ => m.name,
      };
    }).toList();

    return '${modifierStrings.join('+')}+$baseKey';
  }

  /// Serialise a [ControllerButton] for storage. Emits a plain string when
  /// only the name is needed (legacy format), or a map carrying `deviceId`.
  ///
  /// We deliberately don't persist the `IconData` here: known
  /// [ControllerButton.values] restore their const icon by name on decode,
  /// and reconstructing an `IconData` from a JSON-decoded codePoint at
  /// runtime would defeat Flutter's icon-font tree-shaker. Unknown buttons
  /// stay icon-less — same as before this serialisation existed.
  static dynamic _encodeButton(ControllerButton e) {
    if (e.sourceDeviceId == null) {
      return e.name;
    }
    return {
      'name': e.name,
      'deviceId': e.sourceDeviceId,
    };
  }

  String encode() {
    // encode to save in preferences

    return jsonEncode({
      'actions': buttons.map(_encodeButton).toList(),
      if (logicalKey != null) 'logicalKey': logicalKey?.keyId.toString(),
      if (physicalKey != null) 'physicalKey': physicalKey?.usbHidUsage.toString() ?? '0',
      if (modifiers.isNotEmpty) 'modifiers': modifiers.map((e) => e.name).toList(),
      if (touchPosition != Offset.zero) 'touchPosition': {'x': touchPosition.dx, 'y': touchPosition.dy},
      'trigger': trigger.name,
      // Keep for backward compatibility with older app versions.
      'isLongPress': isLongPress,
      'inGameAction': inGameAction?.name,
      'inGameActionValue': inGameActionValue,
      'androidAction': androidAction?.name,
      'androidIntentAction': androidIntentAction,
      'command': command,
      'screenshotPath': screenshotPath,
    });
  }

  static KeyPair? decode(String data) {
    // decode from preferences
    final decoded = jsonDecode(data);

    // Support both percentage-based (new) and pixel-based (old) formats for backward compatibility
    final Offset touchPosition = decoded.containsKey('touchPosition')
        ? Offset(
            (decoded['touchPosition']['x'] as num).toDouble(),
            (decoded['touchPosition']['y'] as num).toDouble(),
          )
        : Offset.zero;

    List<ControllerButton> decodeButton(dynamic raw) {
      String? name;
      String? deviceId;

      if (raw is String) {
        name = raw;
      } else if (raw is Map) {
        name = raw['name']?.toString();
        // Older builds stored BLE ids upper-case (see ble_device_ids.dart).
        deviceId = canonicalBleDeviceIdOrNull(raw['deviceId']?.toString());
      }

      if (name == null) {
        return const [];
      }

      // A name older builds saved for a button that has since been split
      // (a Zwift paddle, now inward and outward): the mapping applies to
      // every button it became, on the same device. Saving writes the new
      // names, so this runs once per stored keymap.
      final replacements = ZwiftButtons.legacyNames[name];
      if (replacements != null) {
        return [for (final button in replacements) button.copyWith(sourceDeviceId: deviceId)];
      }

      // Known buttons get their const icon back automatically because
      // ControllerButton.values carries it in the static definition. We
      // never reconstruct an IconData from the encoded payload — that
      // would block icon-font tree-shaking.
      final baseButton = ControllerButton.values.firstOrNullWhere((element) => element.name == name);

      if (baseButton != null) {
        return [baseButton.copyWith(sourceDeviceId: deviceId)];
      }

      return [ControllerButton(name, sourceDeviceId: deviceId)];
    }

    final buttons = (decoded['actions'] as List).expand<ControllerButton>(decodeButton).toList();
    if (buttons.isEmpty) {
      return null;
    }

    // Decode modifiers if present
    final List<ModifierKey> modifiers = decoded.containsKey('modifiers')
        ? (decoded['modifiers'] as List)
              .map<ModifierKey?>((e) => ModifierKey.values.firstOrNullWhere((element) => element.name == e))
              .whereType<ModifierKey>()
              .toList()
        : [];

    final rawCommand = decoded['command']?.toString().trim();
    final rawScreenshotPath = decoded['screenshotPath']?.toString().trim();
    final rawLegacyShortcutName = decoded['shortcutName']?.toString().trim();
    final rawAndroidIntentAction = decoded['androidIntentAction']?.toString().trim();

    final decodedTrigger = decoded.containsKey('trigger')
        ? ButtonTrigger.values.firstOrNullWhere((element) => element.name == decoded['trigger'])
        : null;

    return KeyPair(
      buttons: buttons,
      logicalKey: decoded.containsKey('logicalKey') && int.parse(decoded['logicalKey']) != 0
          ? LogicalKeyboardKey(int.parse(decoded['logicalKey']))
          : null,
      physicalKey: decoded.containsKey('physicalKey') && int.parse(decoded['physicalKey']) != 0
          ? PhysicalKeyboardKey(int.parse(decoded['physicalKey']))
          : null,
      modifiers: modifiers,
      touchPosition: touchPosition,
      trigger:
          decodedTrigger ?? ((decoded['isLongPress'] ?? false) ? ButtonTrigger.longPress : ButtonTrigger.singleClick),
      inGameAction: decoded.containsKey('inGameAction')
          ? InGameAction.values.firstOrNullWhere((element) => element.name == decoded['inGameAction'])
          : null,
      inGameActionValue: decoded['inGameActionValue'],
      androidAction: decoded.containsKey('androidAction')
          ? AndroidSystemAction.values.firstOrNullWhere((element) => element.name == decoded['androidAction'])
          : null,
      androidIntentAction: rawAndroidIntentAction != null && rawAndroidIntentAction.isNotEmpty
          ? rawAndroidIntentAction
          : null,
      command: rawCommand != null && rawCommand.isNotEmpty
          ? rawCommand
          : (rawLegacyShortcutName != null && rawLegacyShortcutName.isNotEmpty ? rawLegacyShortcutName : null),
      screenshotPath: rawScreenshotPath != null && rawScreenshotPath.isNotEmpty ? rawScreenshotPath : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KeyPair &&
          runtimeType == other.runtimeType &&
          physicalKey == other.physicalKey &&
          logicalKey == other.logicalKey &&
          modifiers == other.modifiers &&
          touchPosition == other.touchPosition &&
          trigger == other.trigger &&
          inGameAction == other.inGameAction &&
          inGameActionValue == other.inGameActionValue &&
          androidAction == other.androidAction &&
          androidIntentAction == other.androidIntentAction &&
          command == other.command &&
          screenshotPath == other.screenshotPath;

  @override
  int get hashCode => Object.hash(
    physicalKey,
    logicalKey,
    modifiers,
    touchPosition,
    trigger,
    inGameAction,
    inGameActionValue,
    androidAction,
    androidIntentAction,
    command,
    screenshotPath,
  );

  bool get isProAction =>
      command != null && command!.trim().isNotEmpty ||
      screenshotPath != null && screenshotPath!.trim().isNotEmpty ||
      isSpecialKey ||
      inGameAction == InGameAction.screenRecording ||
      inGameAction == InGameAction.switchApp ||
      (androidAction != null && core.logic.showLocalControl && core.actionHandler is AndroidActions) ||
      (androidIntentAction != null &&
          androidIntentAction!.trim().isNotEmpty &&
          core.logic.showLocalControl &&
          core.actionHandler is AndroidActions);
}

enum ButtonTrigger {
  singleClick,
  doubleClick,
  longPress;

  String get title {
    final l = AppLocalizations.current;
    return switch (this) {
      ButtonTrigger.singleClick => l.triggerSingleClick,
      ButtonTrigger.doubleClick => l.triggerDoubleClick,
      ButtonTrigger.longPress => l.triggerLongPress,
    };
  }
}
