import 'package:bike_control/main.dart' show recordError;
import 'package:flutter/foundation.dart';

/// The screens that tell the help assistant where the rider is. [wire] goes
/// into the entry point (`screen_<wire>`), which the server checks against
/// `^[a-z_]+$`, at most 40 characters in all.
enum AssistantScreenId {
  ride('ride'),
  devices('devices'),
  activity('activity'),
  settings('settings'),
  trainerDetails('trainer_details'),
  deviceDetails('device_details'),
  buttonEdit('button_edit'),
  trainerConnection('trainer_connection'),
  networkCheck('network_check'),
  virtualShifting('virtual_shifting'),
  zoneMode('zone_mode');

  final String wire;
  const AssistantScreenId(this.wire);
}

/// What the rider was looking at when they opened the assistant: the screen's
/// title as the app shows it and a few facts that screen shows which the setup
/// context does not already send. A snapshot, taken when the assistant opens.
@immutable
class AssistantScreenContext {
  /// The server keeps at most this many details, each at most [maxDetailLength].
  static const int maxDetails = 10;
  static const int maxDetailLength = 200;

  final AssistantScreenId id;
  final String name;
  final List<String> details;

  /// The questions to suggest, when they depend on what the screen shows
  /// rather than on [id] alone (a sensor's page has no buttons to ask about).
  /// Empty: the general examples. Null: the ones for [id].
  final List<String>? suggestions;

  const AssistantScreenContext({required this.id, required this.name, this.details = const [], this.suggestions});

  /// Where the assistant was opened from, stored with each question.
  String get entryPoint => 'screen_${id.wire}';

  /// The `context.screen` the request sends.
  Map<String, dynamic> toJson() => {
    'name': _clip(name.trim()),
    'details': [
      for (final d in details.map((d) => d.trim()).where((d) => d.isNotEmpty).take(maxDetails)) _clip(d),
    ],
  };

  static String _clip(String text) =>
      text.length <= maxDetailLength ? text : '${text.substring(0, maxDetailLength - 1)}…';
}

/// Builds a screen's context when the assistant opens, so its details are
/// what the screen shows at that moment.
typedef AssistantScreenBuilder = AssistantScreenContext Function();

/// Which screen is on top, for the assistant: the shell's tab underneath, and
/// the pages pushed above it (see `AssistantScreen`), latest on top. A page
/// leaving hands the screen back to the one below it.
class AssistantScreenRegistry {
  final ValueNotifier<AssistantScreenBuilder?> _current = ValueNotifier(null);
  AssistantScreenBuilder? _tab;
  final List<_Entry> _pages = [];

  /// The builder of the screen on top; changes when a page comes or goes, or
  /// the tab changes with no page above it.
  ValueListenable<AssistantScreenBuilder?> get current => _current;

  /// The shell's tab; null when the shell is gone.
  void setTab(AssistantScreenBuilder? builder) {
    _tab = builder;
    _sync();
  }

  /// A page came on top. Pass the returned token to [remove] when it leaves.
  Object push(AssistantScreenBuilder builder) {
    final entry = _Entry(builder);
    _pages.add(entry);
    _sync();
    return entry;
  }

  void remove(Object token) {
    if (_pages.remove(token)) _sync();
  }

  /// The screen on top, as it is now. Null without one, or when its details
  /// could not be read (recorded).
  AssistantScreenContext? snapshot() => read(_current.value);

  /// [builder]'s screen as it is now; null when it can't be read (recorded).
  static AssistantScreenContext? read(AssistantScreenBuilder? builder) {
    if (builder == null) return null;
    try {
      return builder();
    } catch (e, s) {
      recordError(e, s, context: 'AssistantScreenRegistry.snapshot');
      return null;
    }
  }

  void _sync() => _current.value = _pages.isNotEmpty ? _pages.last.builder : _tab;
}

class _Entry {
  final AssistantScreenBuilder builder;
  _Entry(this.builder);
}
