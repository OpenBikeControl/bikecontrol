import 'dart:async';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/sensors/ble_sensor_device.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/pages/proxy_device_details/metric_card.dart';
import 'package:bike_control/services/sensors/sensor_hub.dart';
import 'package:bike_control/services/sensors/health_kit_channel.dart';
import 'package:bike_control/services/sensors/health_kit_sensor_source.dart';
import 'package:bike_control/services/sensors/sensor_quantity.dart';
import 'package:bike_control/services/sensors/sensor_source.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/units.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/proxy_bike_definition.dart';
import 'package:prop/prop.dart' show LogLevel;
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// The Sensors page's signal list — POWER / HEART / CADENCE / SPEED — and the
/// app's one sensor surface: each row shows the live value, where it comes
/// from, and (when there is anything to choose) the list of sources, so a
/// rider can replace the trainer's own reading with a sensor of their own.
///
/// [device] is the trainer the readings fall back to. It is optional so the
/// list also works without a trainer: the fallback then reads "No source"
/// and the speed row, which only a trainer can fill, is left out.
/// `core.sensors` (the external-sensor selection) always wins when it
/// resolves to a value — see `_quantityRow`.
///
/// A quantity with no possible source besides the trainer gets no list at
/// all — see [_sourceOptionsFor].
class LiveMetricsSection extends StatefulWidget {
  final ProxyDevice? device;

  /// True on `ProxyDeviceDetailsPage`'s call site only — preserves this
  /// section's pre-existing behavior there exactly: a trainer that is
  /// present but has nothing to report yet (not connected, or connected
  /// without a parsed fitness definition) renders nothing at all, so a
  /// rider looking at THAT trainer's own page never sees a "--"-filled grid
  /// where there used to be nothing (see `build`).
  ///
  /// The home page's mount leaves this false: unlike a per-trainer page, it
  /// is reachable with no trainer bridged at all, so it is the only route
  /// standalone mode has to the source control — it must always render.
  final bool hideWhenDeviceHasNoMetrics;

  const LiveMetricsSection({super.key, this.device, this.hideWhenDeviceHasNoMetrics = false});

  @override
  State<LiveMetricsSection> createState() => _LiveMetricsSectionState();
}

class _LiveMetricsSectionState extends State<LiveMetricsSection> {
  late StreamSubscription<BaseDevice> _connectionSub;

  // The bridge exposes the trainer's raw values as getters. Its primary
  // notifiers can stay silent while an external meter holds a steady value.
  final _trainerReadings = {for (final q in SensorHub.comparable) q: ValueNotifier<int?>(null)};
  Timer? _trainerTimer;

  void _watchTrainer() {
    _trainerTimer?.cancel();
    if (widget.device == null) return;
    void sample() {
      for (final entry in _trainerReadings.entries) {
        entry.value.value = core.sensors.selectionFor(entry.key) == null
            ? null
            : core.sensors.trainerReading?.call(entry.key);
      }
    }

    sample();
    _trainerTimer = Timer.periodic(const Duration(seconds: 1), (_) => sample());
  }

  @override
  void didUpdateWidget(LiveMetricsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.device != oldWidget.device) _watchTrainer();
  }

  /// The exact `HealthKitSensorSource` instance [_onHealthKitModeChanged] is
  /// subscribed to — kept so [dispose] removes the listener from the SAME
  /// instance even if `core.connection.healthKitSource` gets swapped or
  /// cleared meanwhile (tests reassign it directly; production never does,
  /// but nothing here assumes that).
  HealthKitSensorSource? _healthKitModeListenerSource;

  @override
  void initState() {
    super.initState();
    _watchTrainer();
    // A source control's candidate list (registered + nearby sensors) and
    // "connecting" vs "connected" state can change independently of the
    // `ValueListenable`s the cards already bind to — e.g. a nearby strap
    // appearing makes an omitted control appear, and a fresh registration
    // flips "connecting" to "connected" without `droppedOut` ever changing
    // (it can already be false for both, per `SensorHub.select`'s not-found
    // branch). Mirrors the listener the deleted `SensorQuantitySelector` used
    // for the same reason.
    _connectionSub = core.connection.connectionStream.listen((_) {
      if (mounted) setState(() {});
    });
    // `connectHealthKit`/HealthKit sample delivery do not emit on
    // `connectionStream` (that stream is BLE-device events only), so a mode
    // flip — session <-> passive, most importantly, which flips the passive
    // subtitle text on an already-selected row — needs its own listener.
    _healthKitModeListenerSource = core.connection.healthKitSource;
    _healthKitModeListenerSource?.mode.addListener(_onHealthKitModeChanged);
  }

  void _onHealthKitModeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _trainerTimer?.cancel();
    for (final reading in _trainerReadings.values) {
      reading.dispose();
    }
    _connectionSub.cancel();
    _healthKitModeListenerSource?.mode.removeListener(_onHealthKitModeChanged);
    super.dispose();
  }

  _LiveMetrics? _metrics() {
    final device = widget.device;
    if (device == null) return null;
    final proxyDef = device.emulator.composite.firstOfType<ProxyBikeDefinition>();
    if (proxyDef != null) {
      return _LiveMetrics(
        power: proxyDef.powerW,
        heartRate: proxyDef.heartRateBpm,
        cadence: proxyDef.cadenceRpm,
        speed: proxyDef.speedKph,
      );
    }
    final fitnessDef = device.fitnessBike;
    if (fitnessDef != null) {
      return _LiveMetrics(
        power: fitnessDef.powerW,
        heartRate: fitnessDef.heartRateBpm,
        cadence: fitnessDef.cadenceRpm,
        speed: fitnessDef.speedKph,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    final metrics = _metrics();
    // A device that is present but has nothing to report (not yet connected,
    // or connected without a parsed fitness definition) renders nothing at
    // all when the caller asks for that. Without a device the list always
    // renders: it is the only route standalone mode has to the source picker.
    if (device != null && metrics == null && widget.hideWhenDeviceHasNoMetrics) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final units = unitSystemOf(context);
    final cs = Theme.of(context).colorScheme;

    final rows = <Widget>[
      _quantityRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.power,
        icon: LucideIcons.zap,
        label: l10n.sensorQuantityPower,
        unit: 'W',
        trainerValue: metrics?.power,
      ),
      _compareRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.power,
        label: l10n.sensorComparePower,
        unit: 'W',
        trainerValue: metrics?.power,
      ),
      _quantityRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.heartRate,
        icon: LucideIcons.heart,
        label: l10n.sensorQuantityHeartRate,
        unit: 'bpm',
        trainerValue: metrics?.heartRate,
      ),
      _compareRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.heartRate,
        label: l10n.sensorCompareHeartRate,
        unit: 'bpm',
        trainerValue: metrics?.heartRate,
      ),
      _quantityRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.cadence,
        icon: LucideIcons.rotateCw,
        label: l10n.sensorQuantityCadence,
        unit: 'rpm',
        trainerValue: metrics?.cadence,
      ),
      _compareRow(
        context: context,
        l10n: l10n,
        quantity: SensorQuantity.cadence,
        label: l10n.sensorCompareCadence,
        unit: 'rpm',
        trainerValue: metrics?.cadence,
      ),
      // Only a trainer reports speed; without one the row could only ever
      // say "--".
      if (device != null) _speedRow(context, l10n, units, metrics?.speed),
    ];

    return Container(
      key: const ValueKey('live-metrics-list'),
      decoration: BoxDecoration(
        color: cs.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0 && row is! _OwnDivider) Divider(height: 1, color: cs.border),
            row,
          ],
        ],
      ),
    );
  }

  /// The trainer's name, or "No source" when there is no trainer to fall
  /// back to.
  String _trainerLabel(BuildContext context, AppLocalizations l10n) =>
      widget.device?.displayName(context) ?? l10n.sensorSourceNone;

  /// POWER / HEART / CADENCE: the external-sensor selection when it
  /// resolves, else the trainer's own reading. Also carries this quantity's
  /// source list.
  Widget _quantityRow({
    required BuildContext context,
    required AppLocalizations l10n,
    required SensorQuantity quantity,
    required IconData icon,
    required String label,
    required String unit,
    required ValueListenable<int?>? trainerValue,
  }) {
    return ValueListenableBuilder<int?>(
      valueListenable: core.sensors.resolved(quantity),
      builder: (context, external, _) {
        Widget withDeviceValue(int? deviceReading) {
          final value = external ?? deviceReading;
          return ValueListenableBuilder<bool>(
            valueListenable: core.sensors.droppedOut(quantity),
            builder: (context, droppedOut, _) {
              final options = _sourceOptionsFor(context, l10n, quantity, droppedOut, trainerReading: deviceReading);
              final selected = options?.where((o) => o.selected).firstOrNull;
              final onTrainer = selected == null || selected.id == 'trainer';
              final status = BkStatusColors.of(context);
              final muted = Theme.of(context).colorScheme.mutedForeground;
              return SignalRow(
                key: Key('metric-card-${quantity.name}'),
                icon: icon,
                label: label,
                value: value?.toString(),
                unit: unit,
                sourceLabel: onTrainer ? _trainerLabel(context, l10n) : selected.label,
                sourceDotColor: onTrainer
                    ? (widget.device != null && deviceReading != null ? status.success : muted)
                    : selected.state.dotColor(context),
                replaced: widget.device != null && !onTrainer,
                sources: options,
              );
            },
          );
        }

        if (trainerValue == null) return withDeviceValue(null);
        return ValueListenableBuilder<int?>(
          valueListenable: trainerValue,
          builder: (context, deviceReading, _) => withDeviceValue(deviceReading),
        );
      },
    );
  }

  /// "Power sensor for comparison" (and heart rate, cadence): a second
  /// sensor recorded beside the main one, so a ride can compare trainer and
  /// pedals, or strap and watch, afterwards. Never served — the bridge keeps
  /// the main reading. Only there once the main one has a source (picked, or
  /// the trainer reporting it) and another sensor for it is in reach — or
  /// while one is picked, so it can be turned off again.
  Widget _compareRow({
    required BuildContext context,
    required AppLocalizations l10n,
    required SensorQuantity quantity,
    required String label,
    required String unit,
    required ValueListenable<int?>? trainerValue,
  }) {
    Widget slot(int? trainerReading) => ListenableBuilder(
      listenable: Listenable.merge([core.sensors.compareSelection(quantity), _trainerReadings[quantity]]),
      builder: (context, _) {
        final selectedId = core.sensors.compareSelection(quantity).value;
        final mainId = core.sensors.selectionFor(quantity);
        final candidates = _candidatesFor(quantity).where((c) => c.source.id != mainId).toList();
        final mainChosen = mainId != null || (widget.device != null && trainerReading != null);
        // The trainer itself is a sensor for comparison while a picked
        // sensor gives the main reading: pedals as main power, trainer beside.
        // Its own reading, not [trainerReading]: that one already carries
        // the picked sensor's value.
        final trainerOwn = widget.device == null ? null : core.sensors.trainerReading?.call(quantity);
        final trainerOffered = mainId != null && trainerOwn != null;
        final comparesTrainer = selectedId == SensorHub.trainerSource;
        final picked = selectedId != null && selectedId != mainId && !(comparesTrainer && mainId == null);
        if (!picked && !(mainChosen && (candidates.isNotEmpty || trainerOffered))) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Divider(height: 1, color: Theme.of(context).colorScheme.border),
            _compareSignalRow(
              context,
              l10n,
              quantity,
              label,
              unit,
              selectedId,
              mainId,
              candidates,
              trainerOffered: trainerOffered || (comparesTrainer && mainId != null),
              trainerReading: trainerOwn,
            ),
          ],
        );
      },
    );
    if (trainerValue == null) return _OwnDivider(child: slot(null));
    return _OwnDivider(
      child: ValueListenableBuilder<int?>(
        valueListenable: trainerValue,
        builder: (context, reading, _) => slot(reading),
      ),
    );
  }

  Widget _compareSignalRow(
    BuildContext context,
    AppLocalizations l10n,
    SensorQuantity quantity,
    String label,
    String unit,
    String? selectedId,
    String? mainId,
    List<_SourceCandidate> candidates, {
    required bool trainerOffered,
    required int? trainerReading,
  }) {
    final selected = candidates.where((c) => c.source.id == selectedId).firstOrNull;
    final trainerSelected = selectedId == SensorHub.trainerSource && mainId != null;
    final reading = selected?.isConnected == true ? selected!.source.readingFor(quantity) : null;
    return ListenableBuilder(
      listenable: Listenable.merge([?reading]),
      builder: (context, _) {
        final value = core.sensors.compareValue(quantity);
        final options = <MetricSourceOption>[
          MetricSourceOption(
            id: 'off',
            label: l10n.sensorCompareOff,
            subtitle: l10n.sensorCompareOffSubtitle,
            state: MetricSourceState.trainer,
            selected:
                selectedId == null || selectedId == mainId || (selectedId == SensorHub.trainerSource && mainId == null),
            onSelect: () => _selectCompare(quantity, label, null, previous: selected),
          ),
          if (trainerOffered)
            MetricSourceOption(
              id: SensorHub.trainerSource,
              label: _trainerLabel(context, l10n),
              subtitle: trainerSelected && value != null
                  ? l10n.sensorCompareRecordingSubtitle
                  : _candidateSubtitle(
                      l10n,
                      trainerReading == null ? MetricSourceState.waitingForFirstReading : MetricSourceState.connected,
                      isSelected: trainerSelected,
                    ),
              state: trainerReading == null ? MetricSourceState.waitingForFirstReading : MetricSourceState.connected,
              selected: trainerSelected,
              onSelect: () => _selectCompare(quantity, label, null, previous: selected, trainer: true),
            ),
          for (final candidate in candidates)
            () {
              final isSelected = candidate.source.id == selectedId;
              final state = !candidate.isConnected
                  ? (isSelected ? MetricSourceState.connecting : MetricSourceState.notConnected)
                  : !isSelected || value != null
                  ? MetricSourceState.connected
                  : candidate.source.readingFor(quantity).value != null
                  ? MetricSourceState.lost
                  : MetricSourceState.waitingForFirstReading;
              return MetricSourceOption(
                id: candidate.source.id,
                label: candidate.source.displayName,
                subtitle: isSelected && state == MetricSourceState.connected
                    ? l10n.sensorCompareRecordingSubtitle
                    : _candidateSubtitle(l10n, state, isSelected: isSelected),
                state: state,
                selected: isSelected,
                onSelect: () => _selectCompare(quantity, label, candidate, previous: selected),
                onDisconnect: isSelected && candidate.isConnected ? () => candidate.disconnect(forget: true) : null,
              );
            }(),
          if (selectedId != null && selected == null && selectedId != mainId && selectedId != SensorHub.trainerSource)
            MetricSourceOption(
              id: selectedId,
              label: l10n.sensorConnecting,
              subtitle: l10n.sensorSourceConnectingGhostSubtitle,
              state: MetricSourceState.connecting,
              selected: true,
              onSelect: () async {},
            ),
        ];
        final picked = options.where((o) => o.selected).first;
        return SignalRow(
          key: Key('metric-card-compare-${quantity.name}'),
          icon: LucideIcons.gitCompareArrows,
          label: label,
          value: value?.toString(),
          unit: unit,
          sourceLabel: picked.label,
          sourceDotColor: picked.id == 'off'
              ? Theme.of(context).colorScheme.mutedForeground
              : value != null
              ? BkStatusColors.of(context).success
              : picked.state.dotColor(context),
          sources: options,
        );
      },
    );
  }

  /// Picks (or, with null, clears) [quantity]'s comparison sensor. Pro, like
  /// every sensor pick. A sensor not yet connected connects right away:
  /// recording it is what it is for, with or without a bridge. Clearing
  /// disconnects the old sensor unless it still serves something.
  Future<void> _selectCompare(
    SensorQuantity quantity,
    String label,
    _SourceCandidate? candidate, {
    _SourceCandidate? previous,
    bool trainer = false,
  }) async {
    try {
      if ((candidate != null || trainer) && !IAPManager.instance.isProEnabledForCurrentDevice) {
        final granted = await IAPManager.instance.ensureProForFeature(context, featureName: label);
        if (!granted) {
          if (mounted) setState(() {});
          return;
        }
      }
      if (candidate?.authorize case final authorize?) {
        try {
          await authorize();
        } on HealthKitDeniedException {
          if (!mounted) return;
          buildToast(level: LogLevel.LOGLEVEL_WARNING, title: AppLocalizations.of(context).sensorHealthKitDenied);
          setState(() {});
          return;
        }
      }
      core.sensors.selectCompare(quantity, trainer ? SensorHub.trainerSource : candidate?.source.id);
      await core.sensors.persistSelections(core.settings);
      if (candidate != null && !candidate.isConnected) await candidate.connect?.call();
      if (previous != null && previous.source.id != candidate?.source.id) {
        final id = previous.source.id;
        final stillInUse =
            SensorQuantity.values.any((q) => core.sensors.selectionFor(q) == id) || core.sensors.isCompareSource(id);
        if (!stillInUse) await previous.disconnect(forget: false);
      }
      if (mounted) setState(() {});
    } catch (e, s) {
      await recordError(e, s, context: 'LiveMetricsSection._selectCompare');
      rethrow;
    }
  }

  /// SPEED never gets a source list: no sensor in this codebase provides it
  /// (see `BleSensorSource`'s fixed set of characteristics). Reads straight
  /// off the trainer.
  Widget _speedRow(BuildContext context, AppLocalizations l10n, UnitSystem units, ValueListenable<double?>? speed) {
    Widget row(double? v) => SignalRow(
      key: const Key('metric-card-speed'),
      icon: LucideIcons.gauge,
      label: l10n.sensorQuantitySpeed,
      value: v == null ? null : units.fromKph(v).toStringAsFixed(1),
      unit: units.speedSymbol,
      sourceLabel: _trainerLabel(context, l10n),
      sourceDotColor: v != null ? BkStatusColors.of(context).success : Theme.of(context).colorScheme.mutedForeground,
    );
    if (speed == null) return row(null);
    return ValueListenableBuilder<double?>(valueListenable: speed, builder: (context, v, _) => row(v));
  }

  /// [quantity]'s full source-list option set — Trainer first, then every
  /// sensor known to provide it, connected or not — or null to omit the
  /// control entirely: the tile-level invariant that a rider with no
  /// candidate sources at all (nothing registered, nothing nearby, nothing
  /// ever selected) must see no control, full stop. Once something HAS been
  /// selected the control stays, regardless of live candidate visibility, so
  /// the rider can always see what they picked and switch back to Trainer
  /// even if that sensor is currently out of range (the trailing "ghost"
  /// branch below).
  List<MetricSourceOption>? _sourceOptionsFor(
    BuildContext context,
    AppLocalizations l10n,
    SensorQuantity quantity,
    bool droppedOut, {
    required int? trainerReading,
  }) {
    final selectedId = core.sensors.selectionFor(quantity);
    final candidates = _candidatesFor(quantity);
    if (selectedId == null && candidates.isEmpty) return null;

    final options = <MetricSourceOption>[
      MetricSourceOption(
        id: 'trainer',
        label: _trainerLabel(context, l10n),
        subtitle: widget.device == null
            ? l10n.sensorSourceNoneSubtitle
            : trainerReading == null
            ? l10n.sensorSourceTrainerNoReading
            : l10n.sensorSourceTrainerSubtitle,
        state: MetricSourceState.trainer,
        selected: selectedId == null,
        onSelect: () => _select(quantity, null),
      ),
    ];

    var selectionMatched = false;
    for (final candidate in candidates) {
      final isSelected = candidate.source.id == selectedId;
      if (isSelected) selectionMatched = true;
      final state = _candidateState(quantity, candidate, isSelected: isSelected, droppedOut: droppedOut);
      options.add(
        MetricSourceOption(
          id: candidate.source.id,
          label: candidate.source.displayName,
          subtitle: _subtitleFor(l10n, candidate, state, isSelected: isSelected),
          state: state,
          selected: isSelected,
          onSelect: () => _select(quantity, candidate),
          onDisconnect: isSelected && candidate.isConnected ? () => candidate.disconnect(forget: true) : null,
        ),
      );
    }

    // A persisted selection whose sensor has neither registered nor come
    // back into BLE range: the one case with no real candidate to attach a
    // name or a live state to. Ported unchanged from the deleted single-row
    // version's identical fallback.
    if (selectedId != null && !selectionMatched) {
      options.add(
        MetricSourceOption(
          id: selectedId,
          label: l10n.sensorConnecting,
          subtitle: l10n.sensorSourceConnectingGhostSubtitle,
          state: MetricSourceState.connecting,
          selected: true,
          onSelect: () async {},
        ),
      );
    }

    return options;
  }

  /// The plain-English "what does this row mean" line under each source's
  /// own name — the point of the redesigned list per direct author feedback
  /// ("use subtitles ... to explain what each entry means"). Kept next to
  /// [_candidateState] since the two together fully describe a row: the
  /// dot's colour and this text must never disagree.
  ///
  /// [MetricSourceState.connected] is the one state real-world meaning
  /// splits in two depending on [isSelected] — see `_candidateState`'s doc
  /// comment on why a "connected" candidate can be either this quantity's
  /// live source or a sensor already linked for something else entirely.
  String _candidateSubtitle(AppLocalizations l10n, MetricSourceState state, {required bool isSelected}) {
    return switch (state) {
      MetricSourceState.trainer => l10n.sensorSourceTrainerSubtitle,
      MetricSourceState.notConnected => l10n.sensorSourceNotConnectedSubtitle,
      MetricSourceState.connecting => l10n.sensorConnecting,
      MetricSourceState.waitingForFirstReading => l10n.sensorAwaitingFirstReading,
      MetricSourceState.lost => l10n.sensorDroppedOut,
      MetricSourceState.connected =>
        isSelected ? l10n.sensorSourceConnectedSubtitle : l10n.sensorSourceConnectedElsewhereSubtitle,
    };
  }

  /// [_candidateSubtitle], with one HealthKit-specific override: a
  /// selected, passive Apple Health source is only ever going to see
  /// another app's workout, and the rider needs to be told to start one.
  ///
  /// Deliberately keyed on [isSelected] alone, NOT `state ==
  /// MetricSourceState.connected`: a passive source that has not (yet)
  /// delivered a sample sits in `waitingForFirstReading` — droppedOut is
  /// `true` from the moment it registers, since `SensorHub._publish` only
  /// recalculates freshness off `readingFor`, and a `HealthKitModeEvent`
  /// carries no reading. "Waiting for first reading…" would be actively
  /// misleading there (it implies one is imminent); "explain passive mode"
  /// is the right message in every one of `connected` /
  /// `waitingForFirstReading` / `lost`, so long as this IS the rider's
  /// current pick.
  String _subtitleFor(
    AppLocalizations l10n,
    _SourceCandidate candidate,
    MetricSourceState state, {
    required bool isSelected,
  }) {
    final source = candidate.source;
    if (isSelected && source is HealthKitSensorSource && source.mode.value == HealthKitMode.passive) {
      return l10n.sensorSourceHealthKitPassiveSubtitle;
    }
    if (state == MetricSourceState.notConnected && source is HealthKitSensorSource) {
      return l10n.sensorSourceHealthKitSubtitle;
    }
    return _candidateSubtitle(l10n, state, isSelected: isSelected);
  }

  /// Every selectable, non-trainer source for [quantity]: already-registered
  /// ones (connected — see [_SourceCandidate]'s doc comment) from the hub,
  /// plus nearby [BleSensorDevice]s that provide it and are not registered
  /// yet. `registeredIds` also protects against listing an already-connected
  /// device twice for the brief window where it is both registered in the
  /// hub AND still present in `core.connection.devices`.
  List<_SourceCandidate> _candidatesFor(SensorQuantity quantity) {
    final registered = core.sensors.sourcesFor(quantity);
    final registeredIds = registered.map((s) => s.id).toSet();
    final nearby = core.connection.devices.whereType<BleSensorDevice>().where(
      (d) => d.source.provides.contains(quantity) && !registeredIds.contains(d.source.id),
    );
    final healthKit = core.connection.healthKitSource;
    return [
      for (final source in registered)
        _SourceCandidate(
          source,
          isConnected: true,
          // Even an already-registered HealthKit source still routes through
          // `authorizeHealthKit` on (re)select — cheap once granted (no
          // sheet), and keeps this entry's ordering identical to the
          // not-yet-registered one below rather than special-casing which of
          // the two HealthKit ever skips authorization.
          authorize: source is HealthKitSensorSource ? core.connection.authorizeHealthKit : null,
          disconnect: source is HealthKitSensorSource
              ? _disconnectHealthKit
              : ({required bool forget}) => _disconnect(_connectedDeviceFor(source.id), forget: forget),
        ),
      for (final device in nearby)
        _SourceCandidate(
          device.source,
          isConnected: false,
          connect: () => _connectDevice(device),
          disconnect: ({required bool forget}) => _disconnect(device, forget: forget),
        ),
      // Apple Health: always a candidate where the source exists at all
      // (iOS with Health data), whether or not the rider has ever tapped it
      // — that tap is what asks for permission. Listed only once, so skip it
      // here while it is registered (it came through `registered` above).
      if (healthKit != null && quantity == SensorQuantity.heartRate && !registeredIds.contains(healthKit.id))
        _SourceCandidate(
          healthKit,
          isConnected: false,
          authorize: core.connection.authorizeHealthKit,
          connect: core.connection.connectHealthKit,
          disconnect: _disconnectHealthKit,
        ),
    ];
  }

  /// The BLE connect half, lifted out of `_select` unchanged: the consent
  /// flag MUST be persisted before `connectDevice` — `shouldAutoConnect`
  /// reads it and `connect()` early-returns otherwise. Do not reorder.
  Future<void> _connectDevice(BleSensorDevice device) async {
    await core.settings.setSensorAutoConnect(device.device.deviceId, true);
    await core.connection.connectDevice(device);
  }

  /// `core.connection.disconnectHealthKit` alone never reaches this
  /// section's own rebuild: unlike a BLE disconnect (`_disconnect`, which
  /// `setState`s explicitly, mirrored here) or a reading/mode change (which
  /// `_onHealthKitModeChanged` `setState`s off), the bare tear-off used to
  /// sit directly on `_SourceCandidate.disconnect` with nothing driving a
  /// repaint of its own — the ONLY reason the row ever visibly updated was
  /// `HealthKitSensorSource.stop()` flipping `mode` from non-null to null,
  /// which is a no-op (no listener fires) when `mode` was already null,
  /// e.g. the rider disconnects before any mode or sample event ever
  /// arrived. Explicit `setState` here closes that gap regardless of
  /// `mode`'s value.
  Future<void> _disconnectHealthKit({required bool forget}) async {
    await core.connection.disconnectHealthKit(forget: forget);
    if (mounted) setState(() {});
  }

  /// A candidate's own dot state, independent of whether it happens to be
  /// [quantity]'s active selection:
  ///  - not registered: `notConnected` (never linked — tap to connect), or —
  ///    when it IS the active selection — `connecting` (a connect is in
  ///    flight, or a persisted pick is waiting for its sensor to come back
  ///    into range);
  ///  - registered: `connected`, per `SensorHub.register`'s own invariant
  ///    that a registered source is — by construction — currently linked,
  ///    UNLESS it is the active selection and the hub's per-quantity
  ///    freshness flag says otherwise, in which case `waitingForFirstReading`
  ///    / `lost` exactly as the deleted single-row version computed.
  MetricSourceState _candidateState(
    SensorQuantity quantity,
    _SourceCandidate candidate, {
    required bool isSelected,
    required bool droppedOut,
  }) {
    if (!candidate.isConnected) {
      return isSelected ? MetricSourceState.connecting : MetricSourceState.notConnected;
    }
    if (!isSelected || !droppedOut) return MetricSourceState.connected;
    final everReported = candidate.source.readingFor(quantity).value != null;
    return everReported ? MetricSourceState.lost : MetricSourceState.waitingForFirstReading;
  }

  BleSensorDevice? _connectedDeviceFor(String sourceId) {
    for (final device in core.connection.devices.whereType<BleSensorDevice>()) {
      if (device.source.id == sourceId) return device;
    }
    return null;
  }

  /// Picking an external source is a Pro feature — gated ahead of everything
  /// else, since selection has a real side effect on OTHER apps' pairings.
  ///
  /// CRITICAL — ordering ported unchanged from the deleted
  /// `SensorSourcePicker`/`SensorQuantitySelector`, and load-bearing: the
  /// per-device consent flag is persisted BEFORE `connectDevice` is ever
  /// called — `shouldAutoConnect` reads it and `connect()` early-returns
  /// otherwise (`BleHeartRateDevice.shouldAutoConnect`'s doc comment). Do not
  /// reorder.
  ///
  /// ALSO CRITICAL, and new: [_SourceCandidate.authorize] runs AFTER the Pro
  /// gate but BEFORE `core.sensors.select` below — device-confirmed bug fix.
  /// `core.sensors.select` fires `SensorHub.onSelectionChanged` synchronously,
  /// which restarts the BLE/DIRCON bridge transport
  /// (`DirconEmulator._restartTransportAfterChildChange`); if that restart is
  /// still in flight when healthd tries to present the Health permission
  /// sheet in this process, the authorization session itself times out and
  /// the sheet never appears — reproduced as "first tap always fails, second
  /// tap always works" (the second tap's selection was already persisted, so
  /// nothing restarts). Authorizing before the selection changes means the
  /// sheet is shown, and answered, before the transport ever moves.
  Future<void> _select(SensorQuantity quantity, _SourceCandidate? candidate) async {
    try {
      final sourceId = candidate?.source.id;
      if (sourceId != null && !IAPManager.instance.isProEnabledForCurrentDevice) {
        final granted = await IAPManager.instance.ensureProForFeature(
          context,
          featureName: quantityTitle(AppLocalizations.of(context), quantity),
        );
        if (!granted) {
          // Nothing changed in the hub — force a rebuild so the control
          // snaps back to the hub's actual selection instead of lingering on
          // the tapped-but-rejected value.
          if (mounted) setState(() {});
          return;
        }
      }

      // Connection is gated on "would this source be served": with no
      // trainer bridged and Broadcast off, a tap only records intent — the
      // Broadcast switch is the one thing that starts sessions and links
      // (spec, Decision 4). `BroadcastController.turnOn` → `connectSourceById`
      // → `authorizeHealthKit` handles the permission sheet later on that
      // path, and that already runs BEFORE any selection change, so the
      // sheet-starvation bug this method's own ordering guards against
      // cannot return here.
      final served = core.connection.isBridgeRunning || (core.connection.broadcast?.isOn.value ?? false);

      final authorize = served ? candidate?.authorize : null;
      if (authorize != null) {
        try {
          await authorize();
        } on HealthKitDeniedException {
          // Nothing in the hub has changed yet at this point — the
          // selection is still whatever it was before this tap — so there
          // is nothing to revert, unlike the old denial path that used to
          // live around `connect()` below. Just explain and bail.
          if (!mounted) return;
          buildToast(level: LogLevel.LOGLEVEL_WARNING, title: AppLocalizations.of(context).sensorHealthKitDenied);
          setState(() {});
          return;
        }
      }

      // Captured BEFORE `core.sensors.select` below overwrites it — only
      // meaningful in the "back to Trainer" case (`candidate == null`); a
      // pick of an actual sensor never disconnects anything here, so this
      // stays null for that path and the block at the bottom is skipped.
      final previousSourceId = candidate == null ? core.sensors.selectionFor(quantity) : null;
      // Also captured before `core.sensors.select` — see the back-to-Trainer
      // lookup below, which needs candidates keyed to the OLD registration
      // state (e.g. a HealthKit source `_candidatesFor` would otherwise skip
      // once it is no longer this quantity's selection).
      final previousCandidates = _candidatesFor(quantity);

      // Picking the sensor for comparison as the main one swaps the two.
      core.sensors.selectMain(quantity, sourceId);
      // Persists every quantity's CURRENT selection, not just this one — see
      // `SensorHub.persistSelections`.
      await core.sensors.persistSelections(core.settings);

      // Authorization (if any) already succeeded above — see [authorize]'s
      // own block — so `connect()` can no longer throw
      // `HealthKitDeniedException`: the register+start half
      // (`Connection.connectHealthKit`) deliberately never authorizes. No
      // `on HealthKitDeniedException` catch here any more; any other failure
      // falls through to this method's own outer `catch`, which records and
      // rethrows.
      final connect = served ? candidate?.connect : null;
      if (connect != null) await connect();

      // Direct author feedback: "when using 'Trainer' again, it should
      // disconnect the other sensor" — a sensor held connected but unused
      // still occupies the device (many straps/power meters accept only one
      // BLE connection at a time) and drains its battery for nothing.
      //
      // BUT a single sensor can serve MORE THAN ONE quantity — e.g.
      // `BlePowerDevice.provides` is `{power, cadence}` — so a rider who has
      // that meter selected for BOTH and switches only POWER back to
      // Trainer must NOT lose CADENCE too. The naive "sourceId was cleared,
      // disconnect it" version looks correct and silently breaks exactly
      // that rider. So: walk every `SensorQuantity` via `selectionFor` and
      // only disconnect if NONE of them still point at this source. This
      // check has to run AFTER `core.sensors.select` above has already
      // cleared THIS quantity's own pointer — otherwise it would always find
      // its own stale selection and conclude "still in use".
      if (previousSourceId != null) {
        final stillInUse =
            SensorQuantity.values.any((q) => core.sensors.selectionFor(q) == previousSourceId) ||
            core.sensors.isCompareSource(previousSourceId);
        if (!stillInUse) {
          // Reuses the exact same disconnect path the list's explicit
          // disconnect action uses, so the two cannot drift. For a BLE
          // candidate, `_disconnect` no-ops (does nothing, throws nothing)
          // when the id doesn't resolve to any `BleSensorDevice` still in
          // `core.connection.devices` — e.g. a persisted selection whose
          // sensor never actually connected, or one that has since dropped
          // out of range entirely. `disconnectHealthKit` similarly no-ops
          // when not connected. Deliberately unconditional on
          // `previous.isConnected`: a NEARBY strap that was selected but
          // never finished connecting (its own `connect` failed, or is
          // still in flight) is `isConnected == false` here, but it still
          // has its per-device auto-connect consent flag set from the tap
          // that picked it — `_disconnect` is what clears that flag, so
          // skipping it for an unregistered candidate would leave a
          // forgotten strap set to auto-connect on the next scan.
          //
          // `forget: false` here — unlike the explicit disconnect action
          // below (see `_disconnect`'s own doc comment): `core.sensors
          // .select(quantity, sourceId)` above already cleared THIS
          // quantity's pointer, and `stillInUse` just proved no OTHER
          // quantity points at it either, so `forget: true`'s own
          // selection-clearing walk (`Connection._unregisterSensorSource`)
          // would find nothing left to do — the reason it was chosen no
          // longer applies on this path.
          final previous = previousCandidates.where((c) => c.source.id == previousSourceId).firstOrNull;
          if (previous != null) await previous.disconnect(forget: false);
        }
      }

      if (mounted) setState(() {});
    } catch (e, s) {
      // Recorded here with a specific context AND rethrown: the enclosing
      // segment's `LoadingWidget` needs the exception too, to show its own
      // failure toast (see `_MetricSourceSegmentState.build`'s
      // `onErrorCallback`, metric_card.dart).
      await recordError(e, s, context: 'LiveMetricsSection._select');
      rethrow;
    }
  }

  /// A deliberate disconnect, not a transient drop — ordering ported
  /// unchanged from the deleted `SensorSourcePicker._disconnect`. The
  /// consent flag is cleared BEFORE calling `disconnect` so nothing can read
  /// a stale "yes" in the gap between the two calls.
  ///
  /// [forget] defaults to `true` — the list's own explicit disconnect action
  /// (`onDisconnect` above) calls this with no selection cleanup of its own,
  /// so it relies on `forget: true` to drop this quantity's (and any other
  /// quantity's) selection pointing at this source
  /// (`Connection._unregisterSensorSource`), falling back to Trainer. The
  /// Trainer-selection path in `_select` passes `forget: false` instead — it
  /// already cleared every pointer to this source itself before calling
  /// here, so `forget: true`'s selection walk would be a no-op there; see
  /// its own call site comment.
  ///
  /// `persistForget: false` always, deliberately: this is "I'm done with my
  /// strap for now", not "this was never mine" — `true` would hide it from
  /// every future scan via the permanent ignore list.
  ///
  /// `keepInList: true` always: per direct author feedback, a disconnected
  /// sensor must stay in the candidate list and be immediately selectable
  /// again — not vanish until the next scan happens to rediscover it. Reuses
  /// the exact same `Connection.disconnect(keepInList: true)` machinery the
  /// in-place "No connection" picker entry already relies on
  /// (`connection_card.dart`, `onboarding_page.dart`,
  /// `ProxyDevice.reconnectUpstream`) rather than inventing a parallel way to
  /// keep a device round after its own BLE link drops.
  Future<void> _disconnect(BleSensorDevice? device, {bool forget = true}) async {
    if (device == null) return;
    try {
      await core.settings.setSensorAutoConnect(device.device.deviceId, false);
      await core.connection.disconnect(device, forget: forget, persistForget: false, keepInList: true);
      if (mounted) setState(() {});
    } catch (e, s) {
      await recordError(e, s, context: 'LiveMetricsSection._disconnect');
      rethrow;
    }
  }
}

/// The tile's own quantity-scoped label, for the Pro-upgrade dialog's
/// `featureName` only. Kept local to this file rather than resurrecting the
/// deleted `SensorQuantitySelector`'s `SensorQuantityPresentation` extension:
/// nothing else in the surviving tree needs a title per [SensorQuantity] any
/// more.
String quantityTitle(AppLocalizations l10n, SensorQuantity quantity) => switch (quantity) {
  SensorQuantity.heartRate => l10n.sensorQuantityHeartRate,
  SensorQuantity.cadence => l10n.sensorQuantityCadence,
  SensorQuantity.power => l10n.sensorQuantityPower,
  SensorQuantity.speed => l10n.sensorQuantitySpeed,
};

/// One selectable, non-trainer entry. [isConnected] means "registered in the
/// hub" (see `SensorHub.register`'s doc comment). [connect] is non-null only
/// while NOT connected — what a tap on it does; [disconnect] is what the
/// row's disconnect action and the back-to-Trainer walk call. Both are
/// closures rather than a `BleSensorDevice` so a HealthKit candidate and a
/// BLE one go through the same code below.
class _SourceCandidate {
  const _SourceCandidate(
    this.source, {
    required this.isConnected,
    this.authorize,
    this.connect,
    required this.disconnect,
  });

  final SensorSource source;
  final bool isConnected;

  /// Non-null only for the HealthKit candidate. `_select` awaits this BEFORE
  /// `core.sensors.select(...)` — see that method's own doc comment on why
  /// the ordering matters. `null` for every BLE candidate: a BLE connect has
  /// its own consent gate (`_connectDevice`'s auto-connect flag) and no
  /// permission sheet that can race anything.
  final Future<void> Function()? authorize;
  final Future<void> Function()? connect;
  final Future<void> Function({required bool forget}) disconnect;
}

class _LiveMetrics {
  final ValueListenable<int?> power;
  final ValueListenable<int?> heartRate;
  final ValueListenable<int?> cadence;
  final ValueListenable<double?> speed;

  const _LiveMetrics({
    required this.power,
    required this.heartRate,
    required this.cadence,
    required this.speed,
  });
}

/// A row that draws its own divider above it, or nothing at all when it is
/// hidden.
class _OwnDivider extends StatelessWidget {
  const _OwnDivider({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
