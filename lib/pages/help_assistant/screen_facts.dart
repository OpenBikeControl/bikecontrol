import 'package:bike_control/bluetooth/devices/zwift/zwift_unlock.dart';
import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/bluetooth_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_device.dart';
import 'package:bike_control/pages/home/home_page.dart' show chainProxy;
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/services/assistant_screen.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:prop/emulators/definitions/fitness_bike_definition.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

// The facts each screen tells the assistant: short, in English, and only
// what the setup context (platform, version, trainer app, target, connection
// methods, device names, setup needed, Pro) does not already say. Read when
// the assistant opens; each must stay cheap and synchronous.

/// The shell's tab [section], as the assistant gets it.
AssistantScreenContext shellTabScreen(BuildContext context, AppSection section, ShellController shell) =>
    AssistantScreenContext(
      id: switch (section) {
        AppSection.ride => AssistantScreenId.ride,
        AppSection.devices => AssistantScreenId.devices,
        AppSection.activity => AssistantScreenId.activity,
        AppSection.settings => AssistantScreenId.settings,
      },
      name: section.label(context),
      details: switch (section) {
        AppSection.ride => rideFacts(),
        AppSection.devices => devicesFacts(),
        AppSection.activity => activityFacts(shell),
        AppSection.settings => settingsFacts(),
      },
    );

/// Settings: what its "Trainer app & connection" row shows — the trainer
/// app is in the setup already, so only whether one is chosen and whether each
/// connection method reaches it — and the plan.
List<String> settingsFacts({PlanTier Function() plan = currentPlanTier}) => [
  if (core.settings.getTrainerApp() == null) 'Trainer app & connection: not set up',
  ...connectionMethodFacts(),
  'Plan: ${plan().name}',
];

/// Ride: the bridged trainer, how it shifts and the gear it is in, how many
/// gears a shift button moves, and whether each connection method has the
/// trainer app.
List<String> rideFacts() {
  final proxy = chainProxy();
  final keyPairs = core.actionHandler.supportedApp?.keymap.keyPairs ?? const [];
  final gearsPerPress = keyPairs
      .where((k) => k.inGameAction == InGameAction.shiftUp || k.inGameAction == InGameAction.shiftDown)
      .map((k) => k.gearsPerPress)
      .fold(1, (a, b) => a > b ? a : b);
  return [
    if (proxy == null) 'No smart trainer connected' else 'Smart trainer: ${trainerState(proxy)}',
    if (proxy?.fitnessBike case final definition?) ...shiftingFacts(definition),
    if (gearsPerPress > 1) 'Gears per shift press: $gearsPerPress',
    ...connectionMethodFacts(),
  ];
}

/// Devices: each device and the state its card shows.
List<String> devicesFacts() {
  final controllers = core.connection.controllerDevices;
  final trainers = core.connection.proxyDevices;
  if (controllers.isEmpty && trainers.isEmpty) return ['No devices found yet'];
  return [
    for (final d in controllers) '$d: ${controllerState(d).join(', ')}',
    for (final t in trainers) 'Trainer $t: ${trainerState(t)}',
  ];
}

/// Activity: the latest alerts the log shows.
List<String> activityFacts(ShellController shell) {
  final alerts = shell.activity.entries.where((e) => e.isAlert).take(3);
  return [
    if (shell.activity.hasErrors.value) 'The log shows an error',
    for (final a in alerts) 'Alert${a.alertLevel == null ? '' : ' (${a.alertLevel!.name})'}: ${a.alertMessage}',
    if (shell.activity.entries.isEmpty) 'The log is empty',
  ];
}

/// A controller's state as its card shows it: connected, battery, firmware,
/// and what it waits for.
List<String> controllerState(BaseDevice device) => [
  device.isConnected ? 'connected' : 'not connected',
  if (device is BluetoothDevice && device.batteryLevel != null) 'battery ${device.batteryLevel}%',
  if (device is ZwiftDevice && device.hasNewerFirmwareVersion)
    'firmware ${device.firmwareVersion} (update to ${device.latestFirmwareVersion} shown)'
  else if (device is ZwiftDevice && device.hasFirmwareBeyondSupported && !(device is ZwiftUnlock && device.isRideV2))
    'firmware ${device.firmwareVersion}, newer than the last supported ${device.latestFirmwareVersion}'
  else if (device is BluetoothDevice && device.firmwareVersion != null)
    'firmware ${device.firmwareVersion}',
  if (device is ZwiftUnlock && device.showsButtonState) ...[
    if (device.buttonState.value.phase == ZwiftButtonPhase.hidden)
      'button status unknown, Zwift service unavailable'
    else if (device.buttonState.value.active)
      'buttons active'
    else
      'button state: ${device.buttonState.value.phase.name}',
    if (device.buttonState.value.deadline case final deadline?)
      '${device.buttonState.value.phase == ZwiftButtonPhase.expiring ? "possible lock" : "next check"} at $deadline',
  ],
  if (device.setupNeed case final need?)
    switch (need) {
      DeviceSetupNeed.setup => 'waiting for its setup',
      DeviceSetupNeed.unlock => 'waiting for unlock',
    },
];

/// A trainer's state: whether BikeControl reaches it and bridges it.
String trainerState(ProxyDevice trainer) => [
  trainer.isBridged
      ? 'bridged to the trainer app'
      : trainer.isConnected
      ? 'connected, not bridged'
      : 'not connected',
  if (trainer.isConnectedListenable.value) 'trainer app holds the virtual trainer',
].join(', ');

/// How the trainer shifts and the gear it is in.
List<String> shiftingFacts(FitnessBikeDefinition definition) => [
  'Virtual shifting mode: ${definition.virtualShiftingMode.value.name}',
  'Gear ${definition.currentGear.value} of ${definition.gearRatios.value.length}',
  'Trainer mode: ${definition.trainerMode.value.name}',
];

/// Whether each connection method in use has the trainer app.
List<String> connectionMethodFacts() => [
  for (final t in core.logic.enabledTrainerConnections)
    '${t.title}: ${t.isConnected.value
        ? 'trainer app connected'
        : t.isStarted.value
        ? 'waiting for the trainer app'
        : 'not started'}',
];
