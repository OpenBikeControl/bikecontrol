import 'dart:collection';

/// A bounded, newest-kept ring of timestamped log lines for the support bundle.
///
/// [Connection] keeps two of these: one for app-level events (shifts, ERG
/// targets, errors) and one for the verbose DirCon/trainer wire trace. Keeping
/// them separate means a high-rate trace can never evict the high-level events
/// a support bundle needs — the ThinkRider XX Pro beta bundle arrived as
/// 2000/2000 wire-trace frames with zero app entries because both shared one
/// buffer, which made every trainer-control issue undiagnosable.
class SupportLogBuffer {
  SupportLogBuffer(this.cap, {this.windowCap = 100000}) : assert(cap > 0), assert(windowCap >= cap);

  /// Maximum number of entries retained; older entries are dropped first.
  final int cap;

  /// When set, every entry younger than this is kept as well, beyond [cap]
  /// (the developer account: the complete last minutes of a ride).
  Duration? keepAllWithin;

  /// Hard bound while [keepAllWithin] is set, so a runaway trace cannot
  /// exhaust memory.
  final int windowCap;

  final _entries = ListQueue<({DateTime date, String entry})>();

  /// Oldest-to-newest view of the retained entries.
  List<({DateTime date, String entry})> get entries => _entries.toList(growable: false);

  void add(String entry, {DateTime? at}) {
    final date = at ?? DateTime.now();
    _entries.add((date: date, entry: entry));
    final window = keepAllWithin;
    final cutoff = window == null ? null : date.subtract(window);
    while (_entries.length > cap &&
        (cutoff == null || _entries.length > windowCap || _entries.first.date.isBefore(cutoff))) {
      _entries.removeFirst();
    }
  }

  void clear() => _entries.clear();
}
