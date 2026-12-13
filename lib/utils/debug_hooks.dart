import 'dart:convert';
import 'dart:developer' as developer;

import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_gear.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/pages/proxy_device_details/gear_ratios_editor_page.dart';
import 'package:bike_control/services/sensors/pedalling_simulation.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/emulators/definitions/trainer_own_gear.dart';

/// Debug-build service extensions for driving and inspecting the app from
/// outside, through the Dart VM service (`ext.bikecontrol.*`). Not registered
/// in release or profile builds.
///
/// - `ext.bikecontrol.state`: the selected trainer app, connected OBC apps and
///   every bridged trainer's gear, ratio, mode and gear settings.
/// - `ext.bikecontrol.press?action=<InGameAction name>`: one press, the way a
///   controller's goes (e.g. `shiftUp`, `shiftDown`, `frontShift`).
/// - `ext.bikecontrol.set?key=useTrainerGears|frontShiftEnabled&value=true|false`: changes the
///   active shifting config of the first connected bridged trainer.
/// - `ext.bikecontrol.pedalling?on=true|false`: the simulated rider.
/// - `ext.bikecontrol.trainerGear?gear=N&min=N&max=N[&label=…]`: the first
///   connected bridged trainer reports its own gear, as a trainer that shifts by
///   itself would; `trainerGear` with no `gear` clears it. `set?key=useTrainerGears`
///   rides it.
void registerDebugHooks() {
  if (!kDebugMode) return;
  _register('state', (_) async => _state());
  _register('press', (params) async {
    final name = params['action'];
    final action = InGameAction.values.where((a) => a.name == name).firstOrNull;
    if (action == null) throw ArgumentError('unknown action $name');
    final result = await core.actionHandler.performInGameAction(action, source: 'debugHook');
    return {'result': result.runtimeType.toString(), 'message': result.message, ..._state()};
  });
  _register('set', (params) async {
    final proxy = _bridged().firstOrNull;
    if (proxy == null) throw StateError('no connected bridged trainer');
    final value = params['value'] == 'true';
    switch (params['key']) {
      case 'useTrainerGears':
        await updateActiveShiftingConfig(proxy, (c) => c.copyWith(useTrainerGears: value));
      case 'frontShiftEnabled':
        await updateActiveShiftingConfig(proxy, (c) => c.copyWith(frontShiftEnabled: value));
        proxy.fitnessBike?.setFrontShiftEnabled(value);
      default:
        throw ArgumentError('unknown key ${params['key']}');
    }
    return _state();
  });
  _register('trainerGear', (params) async {
    final proxy = _bridged().firstOrNull;
    if (proxy == null) throw StateError('no connected bridged trainer');
    final gear = int.tryParse(params['gear'] ?? '');
    proxy.reportTrainerOwnGear(
      gear == null
          ? null
          : TrainerOwnGear(
              gear: gear,
              min: int.parse(params['min'] ?? '1'),
              max: int.parse(params['max'] ?? '24'),
              label: params['label'],
            ),
    );
    return _state();
  });
  _register('pedalling', (params) async {
    final sim = core.pedallingSimulation;
    params['on'] == 'true'
        ? sim.start(params['pace'] == 'fast' ? PedallingPace.fast : PedallingPace.easy)
        : sim.stop();
    return {'pedalling': sim.isRunning.value};
  });
  _register('trainerSim', (params) async {
    final sim = core.trainerSimulation;
    params['on'] == 'true' ? sim.start() : sim.stop();
    return {'trainerSim': sim.isRunning.value};
  });
}

Iterable<ProxyDevice> _bridged() => core.connection.proxyDevices.where((p) => p.isConnected);

Map<String, Object?> _state() => {
  'trainerApp': core.settings.getTrainerApp()?.name,
  'obcApps': [
    for (final sink in [core.obpMdnsEmulator, core.obpBluetoothEmulator])
      if ((sink as GearStateSink).connectedApp.value case final app?) app.appId,
  ],
  'pedalling': core.pedallingSimulation.isRunning.value,
  'trainerSim': {
    'running': core.trainerSimulation.isRunning.value,
    'grade': core.trainerSimulation.grade.value,
    'elapsedSeconds': core.trainerSimulation.elapsedSeconds.value,
  },
  'trainers': [
    for (final proxy in core.connection.proxyDevices)
      {
        'name': proxy.trainerKey,
        'connected': proxy.isConnected,
        'reportsGearToApp': proxy.reportsGearToApp,
        if (proxy.fitnessBike case final def?) ...{
          'mode': def.trainerMode.value.name,
          'gear': def.currentGear.value,
          'maxGear': def.maxGear,
          'ratio': def.gearRatio.value,
          'frontShift': def.frontShiftEnabled,
          'frontRing': def.frontRing.value.name,
          'appSendsNoWind': def.appSendsNoWind.value,
          'trainerGearsInEffect': def.trainerGearsInEffect.value,
          'trainerOwnGear': def.trainerOwnGear.value?.toString(),
        },
      },
  ],
};

void _register(String name, Future<Map<String, Object?>> Function(Map<String, String> params) handler) {
  developer.registerExtension('ext.bikecontrol.$name', (method, params) async {
    try {
      return developer.ServiceExtensionResponse.result(jsonEncode(await handler(params)));
    } catch (e) {
      return developer.ServiceExtensionResponse.error(developer.ServiceExtensionResponse.extensionError, '$e');
    }
  });
}
