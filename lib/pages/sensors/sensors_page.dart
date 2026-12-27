import 'package:bike_control/widgets/ui/bk_page_header.dart';
import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_sensor_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/pages/home/chain_state.dart';
import 'package:bike_control/pages/home/home_page.dart' show chainProxy;
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/pages/proxy_device_details/live_metrics_section.dart';
import 'package:bike_control/pages/sensors/sensor_transport_requirements.dart';
import 'package:bike_control/services/sensors/broadcast_controller.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/widgets/home/ampel.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:bike_control/widgets/ui/type_scale.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:prop/emulators/dircon_emulator.dart';
import 'package:prop/prop.dart' show LogLevel;
import 'package:bike_control/services/sensors/sensor_battery_alerts.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:bike_control/widgets/ui/bk_page_column.dart';

/// The trainer whose readings the Sensors page falls back to: the chain's
/// trainer, once it is actually connected. Null without one.
ProxyDevice? sensorsTrainer() {
  final proxy = chainProxy();
  if (proxy == null || !(proxy.isConnected || proxy.isBridged)) return null;
  return proxy;
}

/// Where every value BikeControl hands on comes from: one row per signal,
/// with its live reading and its source, so a rider can replace a trainer
/// reading with a sensor of their own.
///
/// With a trainer connected the values already travel through the bridge,
/// so that is all there is. Without one, the Send card below the list puts
/// the picked sensors on air as "BikeControl" — Bluetooth or Network.
/// "Found sensors" lists every source in reach, the trainer included.
class SensorsPage extends StatefulWidget {
  const SensorsPage({super.key, this.ensureTransportReady});

  /// Pre-flights the transport's platform grant before the switch turns on;
  /// defaults to [ensureSensorTransportReady]. Injectable because the real
  /// check is platform-gated and prompts through the OS.
  final Future<bool> Function(BuildContext context, RetrofitMode transport)? ensureTransportReady;

  @override
  State<SensorsPage> createState() => _SensorsPageState();
}

class _SensorsPageState extends State<SensorsPage> {
  late final StreamSubscription<BaseDevice> _connectionSub;

  /// The exact controller and client listenable this state subscribed to,
  /// so [dispose] unhooks from the SAME instances even if
  /// `core.connection.broadcast` / `standaloneClientConnected` are swapped
  /// meanwhile (tests reassign them per case; production never does).
  BroadcastController? _broadcast;
  late final ValueListenable<bool> _clientConnected;

  /// The direction of a `turnOn` (`true`) / `turnOff` (`false`) in flight,
  /// null when idle. The switch flips `isOn` only after every source has
  /// connected (seconds, over BLE / HealthKit), and shadcn's `Switch` fires
  /// `onChanged(!value)` on every tap — so without this a second tap
  /// re-enters `turnOn`, double-connects, and shows two toasts.
  bool? _inFlight;

  bool get _pending => _inFlight != null;

  @override
  void initState() {
    super.initState();
    _broadcast = core.connection.broadcast;
    _broadcast?.isOn.addListener(_rebuild);
    _broadcast?.transport.addListener(_rebuild);
    _clientConnected = core.connection.standaloneClientConnected;
    _clientConnected.addListener(_rebuild);
    // The switch is enabled iff anything is selected — the grid below is
    // where that changes, and it rebuilds only itself.
    core.sensors.selectionVersion.addListener(_rebuild);
    // Nearby straps appearing/vanishing decide whether the empty panel shows
    // — same trigger the grid uses for its candidate lists.
    _connectionSub = core.connection.connectionStream.listen((_) => _rebuild());
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _connectionSub.cancel();
    core.sensors.selectionVersion.removeListener(_rebuild);
    _clientConnected.removeListener(_rebuild);
    _broadcast?.transport.removeListener(_rebuild);
    _broadcast?.isOn.removeListener(_rebuild);
    super.dispose();
  }

  bool get _isOn => _broadcast?.isOn.value ?? false;
  bool get _hasSelection => _broadcast?.selectedSourceIds.isNotEmpty ?? false;

  /// "Nothing to pick from at all": no source registered with the hub, no
  /// strap in BLE range, and no Apple Health on this platform. The grid
  /// renders its tiles regardless; this decides whether the "Looking for
  /// sensors…" panel sits above them.
  bool get _noCandidates =>
      core.sensors.sources.isEmpty &&
      core.connection.devices.whereType<BleSensorDevice>().isEmpty &&
      core.connection.healthKitSource == null;

  /// The switch's tap. ON is Pro-gated ahead of everything else — the same
  /// gate the grid's selection uses — then hands to the controller, which
  /// connects every selected source and rolls back on failure so the switch
  /// never lies (spec, Error handling). The controller records the error
  /// itself; this site only explains it to the rider.
  Future<void> _setBroadcast(bool on) async {
    final broadcast = _broadcast;
    if (broadcast == null || _pending) return;
    if (on && !IAPManager.instance.isProEnabledForCurrentDevice) {
      final granted = await IAPManager.instance.ensureProForFeature(
        context,
        featureName: AppLocalizations.current.sensorsBroadcastTitle,
      );
      // The Go-Pro dialog can sit open for as long as the rider likes, and
      // the page may be gone by the time it resolves (a trainer connecting
      // flips the chain away, any route change) — nothing below may touch
      // this state then.
      if (!mounted) return;
      if (!granted) {
        // Nothing changed — snap the switch back to the controller's state.
        _rebuild();
        return;
      }
    }
    if (on) {
      // The transport's own grant (Android BLUETOOTH_ADVERTISE, Apple Local
      // Network) — prompted here, ahead of `turnOn`, so a denial reads as
      // the sheet the rider just declined rather than a failed start after
      // every source was already connected.
      final ready = await (widget.ensureTransportReady ?? ensureSensorTransportReady)(
        context,
        broadcast.transport.value,
      );
      if (!mounted) return;
      if (!ready) {
        _rebuild();
        return;
      }
    }
    setState(() => _inFlight = on);
    try {
      if (on) {
        await broadcast.turnOn();
      } else {
        await broadcast.turnOff();
      }
    } catch (e, s) {
      if (on) {
        // Recorded (with the original stack) inside `BroadcastController
        // .turnOn`, which also rolled back, or its verification that the
        // standalone sink actually came up (the sink records its own
        // failure); this site only tells the rider.
        if (!mounted) return;
        buildToast(level: LogLevel.LOGLEVEL_WARNING, title: AppLocalizations.of(context).sensorConnectFailed);
      } else {
        await recordError(e, s, context: 'SensorsPage.turnOff');
      }
    } finally {
      _inFlight = null;
      _rebuild();
    }
  }

  void _setTransport(RetrofitMode mode) {
    final broadcast = _broadcast;
    if (broadcast == null) return;
    unawaited(
      broadcast
          .setTransport(mode)
          .catchError((Object e, StackTrace s) => recordError(e, s, context: 'SensorsPage.setTransport')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.i18n;
    final isOn = _isOn;
    final hasSelection = _hasSelection;

    final trainer = sensorsTrainer();

    return Scaffold(
      headers: [
        BkPageHeader(title: l10n.sensorsPageTitle),
      ],
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: BkPageColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                trainer != null ? l10n.sensorsLeadTrainer(trainer.displayName(context)) : l10n.sensorsLeadNoTrainer,
                key: const Key('sensors-lead'),
                style: context.typography.small.copyWith(height: 1.45, color: theme.colorScheme.mutedForeground),
              ),
              const Gap(12),
              if (trainer == null && _noCandidates) ...[
                const _EmptyPanel(key: Key('sensors-empty')),
                const Gap(10),
              ],
              LiveMetricsSection(device: trainer),
              // With a trainer the values already travel through the bridge;
              // sending them a second time would only add a duplicate.
              if (trainer == null) ...[
                const Gap(18),
                _SectionHeader(l10n.sensorsBroadcastEyebrow),
                const Gap(8),
                _BroadcastCard(
                  isOn: isOn,
                  hasSelection: hasSelection,
                  pending: _pending,
                  connecting: _inFlight == true,
                  clientName: core.connection.standaloneClientName,
                  transport: _broadcast?.transport.value ?? RetrofitMode.bluetooth,
                  onChanged: _setBroadcast,
                  onTransport: _setTransport,
                ),
                if (!isOn && hasSelection) ...[
                  const Gap(12),
                  Text(
                    l10n.sensorsOffHint,
                    key: const Key('sensors-off-hint'),
                    style: context.typography.xSmall.copyWith(height: 1.4, color: theme.colorScheme.mutedForeground),
                  ),
                ],
              ],
              _FoundSensors(trainer: trainer),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Broadcast card: radio tile with Ampel, eyebrow, title, status line and
/// the switch; below, the Bluetooth / Network choice with one line of
/// explanation for whichever is picked.
class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({
    required this.isOn,
    required this.hasSelection,
    required this.pending,
    required this.connecting,
    required this.clientName,
    required this.transport,
    required this.onChanged,
    required this.onTransport,
  });

  final bool isOn;
  final bool hasSelection;

  /// A turn-on/off is in flight: the switch is held. [connecting] is the
  /// turn-on half of that, when the status line says so — a tap has visible
  /// feedback before the sources answer.
  final bool pending;
  final bool connecting;
  final String? clientName;
  final RetrofitMode transport;
  final ValueChanged<bool> onChanged;
  final ValueChanged<RetrofitMode> onTransport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.i18n;
    final status = connecting
        ? LinkStatus.attention
        : isOn
        ? LinkStatus.ready
        : LinkStatus.off;
    final client = clientName;
    final canToggle = hasSelection && !pending;

    return Card(
      padding: const EdgeInsets.fromLTRB(13, 13, 13, 13),
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              TileWithAmpel(
                status: status,
                pulse: isOn && !pending,
                child: Icon(LucideIcons.radio, size: 22, color: theme.colorScheme.foreground),
              ),
              const Gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.sensorsBroadcastTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.base.copyWith(fontWeight: FontWeight.w700),
                    ),
                    StatusLine(
                      status: status,
                      label: connecting
                          ? l10n.sensorConnecting
                          : !hasSelection
                          ? l10n.sensorsBroadcastPickSource
                          : isOn
                          ? l10n.sensorsBroadcastLive
                          : l10n.sensorsStatusOff,
                      meta: isOn && client != null ? l10n.sensorsClientConnected(client) : null,
                    ),
                  ],
                ),
              ),
              const Gap(8),
              Switch(
                key: const Key('sensors-broadcast-switch'),
                value: isOn,
                enabled: canToggle,
                onChanged: canToggle ? onChanged : null,
              ),
            ],
          ),
          const Gap(12),
          _TransportControl(transport: transport, onChanged: onTransport),
          const Gap(10),
          Text(
            switch (transport) {
              RetrofitMode.wifi => l10n.sensorsTransportNetworkHint,
              _ => l10n.sensorsTransportBluetoothHint,
            },
            style: context.typography.xSmall.copyWith(height: 1.4, color: theme.colorScheme.mutedForeground),
          ),
        ],
      ),
    );
  }
}

/// Two-segment Bluetooth / Network control: a muted track with the chosen
/// segment lifted onto the card surface.
class _TransportControl extends StatelessWidget {
  const _TransportControl({required this.transport, required this.onChanged});

  final RetrofitMode transport;
  final ValueChanged<RetrofitMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.i18n;

    Widget segment({required Key key, required RetrofitMode mode, required IconData icon, required String label}) {
      final selected = transport == mode;
      return Expanded(
        child: SelectedButton(
          key: key,
          value: selected,
          onChanged: (_) => onChanged(mode),
          style: ButtonStyle.ghost().withPadding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7)),
          // The chosen segment lifts onto the card surface — a white pill on
          // the muted track, the same picture the design kit draws.
          selectedStyle: ButtonStyle.ghost()
              .withPadding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7))
              .withBorderRadius(borderRadius: BorderRadius.circular(8))
              .withBackgroundColor(
                color: theme.colorScheme.card,
                hoverColor: theme.colorScheme.card,
                focusColor: theme.colorScheme.card,
              ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: selected ? theme.colorScheme.foreground : theme.colorScheme.mutedForeground),
              const Gap(6),
              Text(
                label,
                style: context.typography.small.copyWith(
                  fontWeight: FontWeight.w600,
                  color: selected ? theme.colorScheme.foreground : theme.colorScheme.mutedForeground,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: theme.colorScheme.muted, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          segment(
            key: const Key('sensors-transport-bluetooth'),
            mode: RetrofitMode.bluetooth,
            icon: LucideIcons.bluetooth,
            label: l10n.sensorsTransportBluetooth,
          ),
          const Gap(3),
          segment(
            key: const Key('sensors-transport-network'),
            mode: RetrofitMode.wifi,
            icon: LucideIcons.wifi,
            label: l10n.sensorsTransportNetwork,
          ),
        ],
      ),
    );
  }
}

/// SIGNALS — the same small-caps header the grid's source lists wear.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        label.toUpperCase(),
        style: context.typography.caption.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: Theme.of(context).colorScheme.mutedForeground,
        ),
      ),
    );
  }
}

/// "Looking for sensors…" — shown above the grid while there is nothing to
/// pick from at all. Dashed, like the home chain's optional card at rest: a
/// slot that will fill itself, not a problem.
class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.i18n;

    return DashedContainer(
      borderRadius: BorderRadius.circular(14),
      color: theme.colorScheme.mutedForeground.withAlpha(110),
      strokeWidth: 5,
      gap: 4,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: theme.colorScheme.muted, borderRadius: BorderRadius.circular(10)),
              child: Icon(LucideIcons.bluetooth, size: 17, color: theme.colorScheme.mutedForeground),
            ),
            const Gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.sensorsEmptyTitle, style: context.typography.base.copyWith(fontWeight: FontWeight.w700)),
                  const Gap(3),
                  Text(
                    l10n.sensorsEmptyBody,
                    style: context.typography.xSmall.copyWith(height: 1.4, color: theme.colorScheme.mutedForeground),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// FOUND SENSORS: every source in reach — the trainer, the sensors already
/// linked, and the ones merely nearby — with its state and what it measures.
/// The picking itself happens on the signal rows above.
class _FoundSensors extends StatelessWidget {
  const _FoundSensors({required this.trainer});

  final ProxyDevice? trainer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.i18n;
    final cs = Theme.of(context).colorScheme;
    final status = BkStatusColors.of(context);
    final broadcast = core.connection.broadcast;
    final served = core.connection.isBridgeRunning || (broadcast?.isOn.value ?? false);
    final selectedIds = {for (final q in SensorQuantity.values) ?core.sensors.selectionFor(q)};
    final registered = core.sensors.sources;
    final registeredIds = {for (final s in registered) s.id};
    final bleSensors = core.connection.devices.whereType<BleSensorDevice>().toList();
    int? batteryOf(String sourceId) {
      for (final device in bleSensors) {
        if (device.source.id == sourceId && device.isConnected) return device.batteryLevel;
      }
      return null;
    }

    final entries = <_FoundEntry>[
      if (trainer case final trainer?)
        _FoundEntry(
          id: 'trainer',
          icon: LucideIcons.bike,
          name: trainer.displayName(context),
          state: l10n.sensorSourceTrainer,
          dot: status.success,
          provides: const [SensorQuantity.power, SensorQuantity.cadence, SensorQuantity.speed],
        ),
      for (final source in registered)
        _FoundEntry(
          id: source.id,
          icon: _iconFor(source.provides),
          name: source.displayName,
          state: l10n.sensorsFoundConnected,
          dot: status.success,
          provides: source.provides.toList(),
          battery: batteryOf(source.id),
        ),
      for (final device in core.connection.devices.whereType<BleSensorDevice>())
        if (!registeredIds.contains(device.source.id))
          _FoundEntry(
            id: device.source.id,
            icon: _iconFor(device.source.provides),
            name: device.source.displayName,
            state: !selectedIds.contains(device.source.id)
                ? l10n.sensorsFoundNearby
                : served
                ? l10n.sensorConnecting
                : l10n.sensorsFoundWaitsForBroadcast,
            dot: selectedIds.contains(device.source.id) ? status.warning : cs.mutedForeground,
            provides: device.source.provides.toList(),
          ),
    ];
    if (entries.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Gap(18),
        _SectionHeader(l10n.sensorsFoundHeader),
        const Gap(8),
        Container(
          decoration: BoxDecoration(
            color: cs.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, entry) in entries.indexed) ...[
                if (i > 0) Divider(height: 1, color: cs.border),
                _FoundRow(entry: entry),
              ],
            ],
          ),
        ),
      ],
    );
  }

  static IconData _iconFor(Set<SensorQuantity> provides) => provides.contains(SensorQuantity.power)
      ? LucideIcons.zap
      : provides.contains(SensorQuantity.heartRate)
      ? LucideIcons.heartPulse
      : LucideIcons.rotateCw;
}

class _FoundEntry {
  const _FoundEntry({
    required this.id,
    required this.icon,
    required this.name,
    required this.state,
    required this.dot,
    required this.provides,
    this.battery,
  });

  final String id;
  final IconData icon;
  final String name;
  final String state;
  final Color dot;
  final List<SensorQuantity> provides;

  /// The sensor's battery in %, while it is connected and reports one.
  final int? battery;
}

class _FoundRow extends StatelessWidget {
  const _FoundRow({required this.entry});

  final _FoundEntry entry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.i18n;
    final measures = [
      // The order of the signal rows above.
      for (final q in const [
        SensorQuantity.power,
        SensorQuantity.heartRate,
        SensorQuantity.cadence,
        SensorQuantity.speed,
      ])
        if (entry.provides.contains(q)) quantityTitle(l10n, q),
    ].join(', ');
    return Padding(
      key: Key('sensors-found-${entry.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: cs.muted, borderRadius: BorderRadius.circular(9)),
            child: Icon(entry.icon, size: 16, color: cs.mutedForeground),
          ),
          const Gap(10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typography.small.copyWith(fontWeight: FontWeight.w600),
                ),
                const Gap(2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: entry.dot),
                      ),
                    ),
                    const Gap(6),
                    Expanded(
                      child: Text(
                        measures.isEmpty ? entry.state : '${entry.state} · $measures',
                        style: context.typography.xSmall.copyWith(color: cs.mutedForeground),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (entry.battery case final battery?) ...[
            const Gap(10),
            _BatteryLevel(battery),
          ],
        ],
      ),
    );
  }
}

/// A sensor's battery, red at or below the low-battery alert's threshold.
class _BatteryLevel extends StatelessWidget {
  const _BatteryLevel(this.level);

  final int level;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = level <= SensorBatteryAlerts.lowThreshold ? cs.destructive : cs.mutedForeground;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 3,
      children: [
        Icon(
          switch (level) {
            >= 60 => LucideIcons.batteryFull,
            >= 40 => LucideIcons.batteryMedium,
            > SensorBatteryAlerts.lowThreshold => LucideIcons.batteryLow,
            _ => LucideIcons.batteryWarning,
          },
          size: 14,
          color: color,
        ),
        Text('$level%', style: context.typography.xSmall.copyWith(color: color)),
      ],
    );
  }
}
