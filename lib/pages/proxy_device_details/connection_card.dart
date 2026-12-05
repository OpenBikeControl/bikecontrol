import 'dart:io';

import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/messages/notification.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/bike_control.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart'
    show SupportedApp, TrainerConnectionType, VsSameDeviceBlock, vsSameDeviceBlock;
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:bike_control/utils/requirements/platform.dart';
import 'package:bike_control/utils/trainer_connect.dart' show passTrainerConnectGate, trainerConnectErrorMessage;
import 'package:bike_control/widgets/status_icon.dart';
import 'package:bike_control/widgets/ui/app_theme.dart' show BkStatusColors;
import 'package:bike_control/widgets/ui/connection_method.dart' show openPermissionSheet;
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:bike_control/widgets/ui/bk_grouped_section.dart' show BkGroupedHeader;
import 'package:bike_control/widgets/ui/colors.dart' show bkAccentText, bkCardShadow;
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:bike_control/widgets/ui/controller_mark.dart';

/// Explains BikeControl's virtual shifting versus the trainer app's own, so
/// the user can pick a connect mode with the trade-offs in hand.
const _helpMeDecideUrl = 'https://bikecontrol.app/blog/virtual-shifting-with-and-without-bikecontrol';

/// The selectable connection entries in the picker. Virtual Shifting is a single
/// consolidated row whose WiFi/Bluetooth transport is switched via an inline
/// toggle; [none] disconnects and lets the trainer app drive shifting itself.
enum _ConnectSelection { virtualShifting, proxy, none }

class ConnectionCard extends StatefulWidget {
  final ProxyDevice device;
  const ConnectionCard({super.key, required this.device});

  @override
  State<ConnectionCard> createState() => _ConnectionCardState();
}

class _ConnectionCardState extends State<ConnectionCard> {
  static const List<_ConnectSelection> _selections = [
    _ConnectSelection.virtualShifting,
    _ConnectSelection.proxy,
    _ConnectSelection.none,
  ];

  /// [_selections] minus Proxy when the trainer app can't find a trainer over
  /// WiFi (Proxy mirrors it over WiFi only) — unless Proxy is what is running
  /// right now, so the card never hides the active mode.
  List<_ConnectSelection> _offeredSelections(_ConnectSelection active) {
    if (ProxyDevice.appTakesTrainerOverWifi(core.settings.getTrainerApp())) return _selections;
    return [
      for (final s in _selections)
        if (s != _ConnectSelection.proxy || active == _ConnectSelection.proxy) s,
    ];
  }

  /// Resolves which concrete Virtual Shifting [RetrofitMode] a fresh connect
  /// should start in: the last saved VS transport if there is one (already
  /// folded into WiFi on a same-device setup, see
  /// [ProxyDevice.savedRetrofitMode]), otherwise the transport mirrored from
  /// the active Trainer Connections (BT wins over WiFi, WiFi when nothing is
  /// enabled).
  RetrofitMode get _initialVsTransport {
    final saved = widget.device.savedRetrofitMode;
    if (saved == RetrofitMode.bluetooth || saved == RetrofitMode.wifi) {
      return _vsTransports.contains(saved) ? saved : _vsTransports.first;
    }
    return _resolvedVirtualShiftingMode;
  }

  /// Whether the trainer app runs on this same device. A Bluetooth bridge can
  /// never be found from the device advertising it — a BLE peripheral is
  /// invisible to a central on the same adapter — so Bluetooth is not a
  /// Virtual Shifting transport here. (Only WiFi loops back.)
  bool get _isSameDevice => core.settings.getLastTarget() == Target.thisDevice;

  /// Why the trainer app, on this same device, can never pick up the bridge
  /// (see [vsSameDeviceBlock]) — null when it can, or when it runs elsewhere.
  /// Then the Virtual Shifting row says so instead of offering a WiFi that
  /// can't work.
  VsSameDeviceBlock? get _sameDeviceBlock {
    final app = core.settings.getTrainerApp();
    if (!_isSameDevice || app == null) return null;
    return vsSameDeviceBlock(app);
  }

  /// Whether a Bluetooth resolution for this trainer is being folded into WiFi
  /// by [_isSameDevice] (see [ProxyDevice.sameDeviceFoldsBluetooth]). Read
  /// fresh on every build: it clears the moment a WiFi connect persists WiFi,
  /// or the target moves off this device.
  bool get _sameDeviceOverridesBluetooth => widget.device.sameDeviceFoldsBluetooth;

  /// The Virtual Shifting transports the selected trainer app can actually find
  /// our trainer on, in the order the toggle offers them. Both for nearly every
  /// app; a single entry hides the toggle rather than offering a dead end.
  List<RetrofitMode> get _vsTransports {
    final app = core.settings.getTrainerApp();
    final supported = app?.virtualShiftingTransports;
    final modes = [
      if ((supported?.contains(TrainerConnectionType.wifi) ?? true) || ProxyDevice.appTakesTrainerOverWifi(app))
        RetrofitMode.wifi,
      if (supported?.contains(TrainerConnectionType.bluetooth) ?? true) RetrofitMode.bluetooth,
    ];
    // An app declaring no transport at all would leave the rider with no way to
    // connect; offer both rather than render an empty toggle.
    if (modes.isEmpty) modes.addAll(const [RetrofitMode.wifi, RetrofitMode.bluetooth]);
    // Same device: Bluetooth is a dead end whatever the app declares — even an
    // app that only pairs over Bluetooth (FulGaz) leaves WiFi as the one
    // transport this card can honestly offer.
    if (_isSameDevice) modes.remove(RetrofitMode.bluetooth);
    return modes.isEmpty ? const [RetrofitMode.wifi] : modes;
  }

  /// Mirrors the active Trainer Connections — BT wins over WiFi, WiFi as the
  /// fallback when no transport is enabled — then falls back to whatever the
  /// trainer app can actually receive.
  RetrofitMode get _resolvedVirtualShiftingMode {
    final transport = core.logic.preferredBridgeTransport(core.logic.enabledTrainerConnections);
    final mode = switch (transport) {
      TrainerConnectionType.bluetooth => RetrofitMode.bluetooth,
      TrainerConnectionType.wifi => RetrofitMode.wifi,
      null => RetrofitMode.wifi,
    };
    return _vsTransports.contains(mode) ? mode : _vsTransports.first;
  }

  /// `true` when at least one Trainer Connection is enabled, OR the user has
  /// picked [Target.otherDevice] — in the latter case BikeControl can always
  /// advertise itself via BT/WiFi for the remote app, regardless of any
  /// Trainer Connection toggles.
  bool get _hasUsableTransport {
    if (core.settings.getLastTarget() == Target.otherDevice) return true;
    return core.logic.preferredBridgeTransport(core.logic.enabledTrainerConnections) != null;
  }

  String get _trainerAppName => core.settings.getTrainerApp()?.name ?? AppLocalizations.of(context).yourTrainerApp;

  /// Permissions that must be granted before the Bluetooth retrofit mode can
  /// start advertising. Empty list on platforms that don't gate BLE peripheral
  /// advertising behind a runtime permission (e.g. iOS).
  List<PlatformRequirement> get _bluetoothAdvertiseRequirements => [
    if (!kIsWeb && Platform.isAndroid) BluetoothAdvertiseRequirement(),
  ];

  /// Verify the Bluetooth-advertise permission before switching into or starting
  /// the Bluetooth retrofit mode. Returns true if all requirements are satisfied
  /// (already granted, or granted after prompting). False if the user declined.
  Future<bool> _ensureBluetoothAdvertisePermissions() async {
    final reqs = _bluetoothAdvertiseRequirements;
    if (reqs.isEmpty) return true;
    await Future.wait(reqs.map((r) => r.getStatus()));
    final notDone = reqs.filter((r) => !r.status).toList();
    if (notDone.isEmpty) return true;
    if (!mounted) return false;
    await openPermissionSheet(context, notDone);
    await Future.wait(reqs.map((r) => r.getStatus()));
    return reqs.every((r) => r.status);
  }

  // ── Actions ─────────────────────────────────────────────────────────────

  /// Handles a radio selection. Selecting "No connection" disconnects the
  /// device (staying on the page); selecting any other entry connects — gated,
  /// for smart trainers, behind the trial + one-time takeover-consent dialog.
  Future<void> _onSelect(_ConnectSelection selection) async {
    final device = widget.device;
    final bool connected = device.isConnected || device.isStartedListenable.value;

    if (selection == _ConnectSelection.none) {
      if (connected) {
        await core.settings.setAutoConnect(device.trainerKey, false);
        // Disconnect in place: keep this device registered (and on the page) so
        // the user can pick Virtual Shifting / Proxy again on the same object.
        await core.connection.disconnect(device, forget: false, persistForget: false, keepInList: true);
      }
      return;
    }

    final RetrofitMode next = selection == _ConnectSelection.proxy ? RetrofitMode.proxy : _initialVsTransport;
    // Virtual shifting runs on the daily trial without Pro; proxy mode needs
    // Pro once the trial period is over.
    if (!await passTrainerConnectGate(context, next)) return;
    if (next == RetrofitMode.bluetooth) {
      final ok = await _ensureBluetoothAdvertisePermissions();
      if (!ok) return;
    }

    if (connected) {
      if (device.retrofitMode.value == next) {
        // Same mode, but the bridge never came up (e.g. the Bluetooth
        // permission was missing and has just been granted): picking it
        // again is the rider's retry, so bring it up.
        if (!device.isStartedListenable.value) await device.reconnectUpstream();
        return;
      }
      await core.settings.setRetrofitMode(device.trainerKey, next);
      try {
        await device.switchRetrofitMode(next);
      } catch (e, s) {
        core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_ERROR, 'Error: ${e.toString()}'));
        recordError(e, s, context: 'Retrofit Switch');
      }
    } else {
      device.setRetrofitMode(next);
      await core.settings.setRetrofitMode(device.trainerKey, next);
      await core.settings.setAutoConnect(device.trainerKey, true);
      // Route through the connection manager (not device.startProxy directly) so
      // the action / connection-state listeners are re-attached. After an
      // in-place "No connection" disconnect those listeners are gone, and a bare
      // startProxy reconnects BLE but never flips isConnected — the connect
      // appears to hang.
      // onChanged drops this Future, so a failed connect (WiFi: the trainer's
      // mDNS name not resolving) has to be handled here, not rethrown into an
      // uncaught crash. Connection._connect has already reset the device.
      try {
        await core.connection.connectDevice(device);
      } catch (e, s) {
        recordError(e, s, context: 'ConnectionCard connect');
        core.connection.signalNotification(
          AlertNotification(
            LogLevel.LOGLEVEL_ERROR,
            trainerConnectErrorMessage(AppLocalizations.current, e, device.toString()),
          ),
        );
      }
    }
  }

  /// Switches the live Virtual Shifting transport via the inline WiFi/BT toggle.
  /// Only reachable while VS is the active (connected) mode.
  Future<void> _onVsTransport(RetrofitMode transport) async {
    final device = widget.device;
    if (device.retrofitMode.value == transport) return;
    if (transport == RetrofitMode.bluetooth) {
      final ok = await _ensureBluetoothAdvertisePermissions();
      if (!ok) return;
    }
    await core.settings.setRetrofitMode(device.trainerKey, transport);
    try {
      await device.switchRetrofitMode(transport);
    } catch (e, s) {
      core.connection.signalNotification(AlertNotification(LogLevel.LOGLEVEL_ERROR, 'Error: ${e.toString()}'));
      recordError(e, s, context: 'Retrofit Switch');
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.device.isStarting,
      builder: (context, starting, _) {
        return ValueListenableBuilder<bool>(
          // Use the stable ProxyDevice wrapper so this stays live across
          // proxy ↔ VS emulator swaps.
          valueListenable: widget.device.isStartedListenable,
          builder: (context, started, _) {
            return ValueListenableBuilder<RetrofitMode>(
              valueListenable: widget.device.retrofitMode,
              builder: (context, mode, _) {
                // While connecting/switching the choice stays on screen and
                // progress shows inline (a spinner in the status icon), rather
                // than swapping the whole card for a placeholder.
                final bool connecting = starting && !started;
                final bool connected = widget.device.isConnected || started;
                final _ConnectSelection selection = (!connected && !connecting)
                    ? _ConnectSelection.none
                    : switch (mode) {
                        RetrofitMode.proxy => _ConnectSelection.proxy,
                        RetrofitMode.wifi || RetrofitMode.bluetooth => _ConnectSelection.virtualShifting,
                      };
                return _openPicker(selection, mode, connecting: connecting);
              },
            );
          },
        );
      },
    );
  }

  /// The bridge's status on top, then the connection choice, always open:
  /// which way BikeControl connects this trainer is the page's main decision,
  /// and folding it away behind the status hid it from the riders who came
  /// here to change it. The selected option carries its own options (Virtual
  /// Shifting's WiFi / Bluetooth).
  Widget _openPicker(_ConnectSelection selection, RetrofitMode mode, {required bool connecting}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: cs.card,
        borderRadius: BorderRadius.circular(16),
        boxShadow: bkCardShadow(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bridgeStatusRow(mode, selection, connecting),
          const Gap(14),
          _modePicker(selection, mode),
        ],
      ),
    );
  }

  /// Bridge (trainer-app-side) connection status, at the top of the card.
  /// Green dot when the trainer app has connected to our advertised bridge,
  /// a spinner while connecting/switching, muted otherwise.
  ///
  /// Reads this device's own state wrappers, not `emulator.*`: in the VS
  /// modes the emulator is the one shared bridge, and a twin entry (the same
  /// trainer over the other transport) released in a path switch keeps
  /// pointing at it — its page would light up with the live twin's bridge.
  Widget _bridgeStatusRow(RetrofitMode mode, _ConnectSelection selection, bool connecting) {
    final connected = widget.device.isConnectedListenable.value;
    final started = widget.device.isStartedListenable.value;
    final IconData icon = switch (mode) {
      RetrofitMode.bluetooth => LucideIcons.bluetooth,
      RetrofitMode.wifi => LucideIcons.wifi,
      RetrofitMode.proxy => LucideIcons.radioTower,
    };
    final l10n = AppLocalizations.of(context);
    // BikeControl is the trainer app: the shifting runs right here, so there
    // is no bridge for another app to pick up. Running is the whole of it,
    // and asking the rider to choose an entry in a connection screen, or
    // spinning until another app connects, would only read as stuck.
    if (core.settings.getTrainerApp() is BikeControl) {
      final running = selection != _ConnectSelection.none && started;
      final String status = selection == _ConnectSelection.none
          ? l10n.notConnected
          : running
          ? l10n.connected
          : l10n.chainStatusConnecting;
      final title = widget.device.toString();
      return Basic(
        leading: StatusIcon(
          icon: LucideIcons.bike,
          glyph: const TrainerGlyph(),
          status: running,
          started: connecting,
        ),
        title: running ? Text(title).small.semiBold : Text(title).small.muted,
        subtitle: Text(status).xSmall.textMuted,
      );
    }
    // "No connection" selected → nothing is advertising, so the
    // "Choose BikeControl …" instruction doesn't apply; say "Not connected".
    final title = 'Bridge (${widget.device.toString()})';
    return Basic(
      leading: StatusIcon(icon: icon, status: connected, started: started || connecting),
      title: connected ? Text(title).small.semiBold : Text(title).small.muted,
      // The Bluetooth name is only known once advertising runs (Android cuts
      // it to fit the packet), so follow it.
      subtitle: ValueListenableBuilder<String?>(
        valueListenable: widget.device.bluetoothLocalName,
        builder: (context, _, _) {
          final String subtitle = selection == _ConnectSelection.none
              ? l10n.notConnected
              : l10n.chooseBikeControlInConnectionScreen.replaceAll(
                  screenshotMode ? '1337' : 'BikeControl',
                  widget.device.advertisementName,
                );
          return Text(subtitle).xSmall.textMuted;
        },
      ),
    );
  }

  Widget _modePicker(_ConnectSelection selection, RetrofitMode mode) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          children: [
            Expanded(child: BkGroupedHeader(AppLocalizations.of(context).connectModeLabel)),
            // Links out to the blog post comparing BikeControl's virtual
            // shifting against the trainer app's own — the decision this
            // picker is asking the user to make.
            Button(
              style: const ButtonStyle.text(size: ButtonSize.small, density: ButtonDensity.compact),
              onPressed: () => launchUrlString(_helpMeDecideUrl, mode: LaunchMode.externalApplication),
              child: Text(
                AppLocalizations.of(context).helpMeDecide,
                style: context.typography.xSmall.copyWith(color: bkAccentText(context), fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        RadioGroup<_ConnectSelection>(
          value: selection,
          onChanged: (s) => _onSelect(s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (final s in _offeredSelections(selection)) _radioCard(s, selection, mode, cs),
            ],
          ),
        ),
      ],
    );
  }

  Widget _radioCard(
    _ConnectSelection s,
    _ConnectSelection active,
    RetrofitMode mode,
    ColorScheme cs,
  ) {
    final block = s == _ConnectSelection.virtualShifting ? _sameDeviceBlock : null;
    final bool showToggle =
        s == _ConnectSelection.virtualShifting && active == _ConnectSelection.virtualShifting && block == null;
    // The rider chose Bluetooth for this trainer, but the toggle no longer
    // offers it: say why the row runs over WiFi instead of silently dropping
    // their choice. Plain muted text — nothing to dismiss, it goes away on its
    // own once WiFi is persisted or the app moves to another device. Not
    // while a Bluetooth bridge is actually live (see [_transportToggle]) —
    // "using WiFi" would be untrue.
    final bool liveOverBluetooth = active == _ConnectSelection.virtualShifting && mode == RetrofitMode.bluetooth;
    final bool showSameDeviceNote =
        s == _ConnectSelection.virtualShifting && _sameDeviceOverridesBluetooth && !liveOverBluetooth && block == null;
    final selected = s == active;
    return RadioCard<_ConnectSelection>(
      value: s,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(_selectionIcon(s), size: 20, color: selected ? bkAccentText(context) : cs.mutedForeground),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  _selectionLabel(s),
                  style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  _selectionHint(s),
                  style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                ),
                if (showSameDeviceNote)
                  Text(
                    AppLocalizations.of(context).vsTransportSameDeviceNote,
                    style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                  ),
                if (block != null) ...[
                  const Gap(8),
                  _sameDeviceBlockNote(block),
                ],
                // The chosen option's own choice, inside its card.
                if (showToggle) ...[
                  const Gap(10),
                  _transportToggle(mode),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Why virtual shifting can't reach the trainer app on this device, and
  /// the two setups that work — the same explanation onboarding gives.
  Widget _sameDeviceBlockNote(VsSameDeviceBlock block) {
    final l10n = AppLocalizations.of(context);
    final status = BkStatusColors.of(context);
    final explainer = switch (block) {
      VsSameDeviceBlock.bluetoothOnly => l10n.onboardingVsBlockedExplainer(_trainerAppName),
      VsSameDeviceBlock.storeAppIsolation => l10n.onboardingVsBlockedExplainerStoreApp(_trainerAppName),
    };
    return Container(
      key: const ValueKey('vs-same-device-blocked'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: status.warningWash,
        border: Border.all(color: status.warning.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Icon(LucideIcons.triangleAlert, size: 14, color: status.warning),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(explainer, style: context.typography.xSmall),
                Text(
                  l10n.vsSameDeviceBlockedFix(_trainerAppName),
                  style: context.typography.xSmall.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Inline WiFi/Bluetooth toggle shown inside the active Virtual Shifting row.
  /// Collapses to a plain label when only one transport is on offer (an app
  /// that takes a single one, see [SupportedApp.virtualShiftingTransports], or
  /// a same-device setup) — there is nothing to pick.
  ///
  /// The transport actually running is always shown, even when it is not on
  /// offer (the target moved to this device while a Bluetooth bridge was
  /// live): the toggle never claims a transport the bridge is not on, and the
  /// offered one stays tappable as the way out.
  Widget _transportToggle(RetrofitMode active) {
    final l10n = AppLocalizations.of(context);
    final offered = _vsTransports;
    final shown = [
      for (final t in const [RetrofitMode.wifi, RetrofitMode.bluetooth])
        if (offered.contains(t) || t == active) t,
    ];
    Widget button(RetrofitMode t) => _transportButton(
      t,
      t == RetrofitMode.bluetooth ? LucideIcons.bluetooth : LucideIcons.wifi,
      t == RetrofitMode.bluetooth ? l10n.connectionBluetooth : l10n.connectionWifi,
      shown.length < 2 || t == active,
    );
    if (shown.length < 2) return button(shown.first);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [button(shown.first), const SizedBox(width: 6), button(shown.last)],
    );
  }

  Widget _transportButton(RetrofitMode transport, IconData icon, String label, bool active) {
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 13),
        Text(label, style: context.typography.xSmall),
      ],
    );
    if (active) {
      return Button(
        style: ButtonStyle.primary(size: ButtonSize.small),
        onPressed: () {},
        child: child,
      );
    }
    return Button(
      style: ButtonStyle.outline(size: ButtonSize.small),
      onPressed: () => _onVsTransport(transport),
      child: child,
    );
  }

  String _selectionLabel(_ConnectSelection s) => switch (s) {
    _ConnectSelection.virtualShifting => AppLocalizations.of(context).virtualShifting,
    _ConnectSelection.proxy => AppLocalizations.of(context).proxyMode,
    _ConnectSelection.none => AppLocalizations.of(context).noConnection,
  };

  String _selectionHint(_ConnectSelection s) {
    final l10n = AppLocalizations.of(context);
    return switch (s) {
      _ConnectSelection.virtualShifting =>
        _hasUsableTransport ? l10n.virtualShiftingHint : l10n.virtualShiftingTransportNeededHint,
      _ConnectSelection.proxy => l10n.proxyModeHint,
      _ConnectSelection.none => l10n.noConnectionHint(_trainerAppName),
    };
  }

  IconData _selectionIcon(_ConnectSelection s) => switch (s) {
    _ConnectSelection.virtualShifting => LucideIcons.arrowLeftRight,
    _ConnectSelection.proxy => LucideIcons.radioTower,
    _ConnectSelection.none => LucideIcons.unplug,
  };
}
