import 'package:bike_control/bluetooth/support_log_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps only the newest [cap] entries', () {
    final buf = SupportLogBuffer(3);
    for (var i = 0; i < 5; i++) {
      buf.add('e$i', at: DateTime(2026, 1, 1, 0, 0, i));
    }
    expect(buf.entries.map((e) => e.entry), ['e2', 'e3', 'e4']);
  });

  test('a wire-trace flood in its own buffer never evicts app-level log entries', () {
    // The regression this guards: app events (shifts, ERG targets, errors) and
    // the verbose DirCon/trainer wire trace used to share one bounded buffer,
    // so a few dozen trace frames per second flushed every high-level event out
    // of a support bundle (the ThinkRider XX Pro +27 bundle was 2000/2000 wire
    // frames, zero app entries). Separate buffers make that impossible.
    final appLog = SupportLogBuffer(500);
    final traceLog = SupportLogBuffer(2000);

    appLog.add('Shifted up to gear 13');
    appLog.add('ERG target: 150 W');
    for (var i = 0; i < 10000; i++) {
      traceLog.add('OUT< frame $i');
    }

    expect(
      appLog.entries.map((e) => e.entry),
      ['Shifted up to gear 13', 'ERG target: 150 W'],
    );
    expect(traceLog.entries, hasLength(2000));
    expect(traceLog.entries.last.entry, 'OUT< frame 9999');
  });

  group('keepAllWithin', () {
    // The developer account keeps every line of the last three minutes, so a
    // bundle sent right after something odd on a ride carries all of it.
    test('keeps every entry younger than the window, beyond [cap]', () {
      final buf = SupportLogBuffer(3)..keepAllWithin = const Duration(minutes: 3);
      final start = DateTime(2026, 1, 1);
      for (var i = 0; i < 100; i++) {
        buf.add('e$i', at: start.add(Duration(seconds: i)));
      }
      expect(buf.entries, hasLength(100));
    });

    test('drops entries older than the window once past [cap]', () {
      final buf = SupportLogBuffer(3)..keepAllWithin = const Duration(minutes: 3);
      final start = DateTime(2026, 1, 1);
      for (var i = 0; i <= 300; i++) {
        buf.add('e$i', at: start.add(Duration(seconds: i)));
      }
      // Newest at 300 s: everything from 120 s on is within three minutes.
      expect(buf.entries.first.entry, 'e120');
      expect(buf.entries.last.entry, 'e300');
    });

    test('still keeps the newest [cap] when the window holds fewer', () {
      final buf = SupportLogBuffer(3)..keepAllWithin = const Duration(minutes: 3);
      final start = DateTime(2026, 1, 1);
      for (var i = 0; i < 3; i++) {
        buf.add('e$i', at: start.add(Duration(hours: i)));
      }
      expect(buf.entries.map((e) => e.entry), ['e0', 'e1', 'e2']);
    });

    test('is bounded by [windowCap] so a runaway trace cannot exhaust memory', () {
      final buf = SupportLogBuffer(3, windowCap: 10)..keepAllWithin = const Duration(minutes: 3);
      final at = DateTime(2026, 1, 1);
      for (var i = 0; i < 50; i++) {
        buf.add('e$i', at: at);
      }
      expect(buf.entries, hasLength(10));
      expect(buf.entries.last.entry, 'e49');
    });

    test('turning it off trims back to [cap] on the next entry', () {
      final buf = SupportLogBuffer(3)..keepAllWithin = const Duration(minutes: 3);
      final start = DateTime(2026, 1, 1);
      for (var i = 0; i < 10; i++) {
        buf.add('e$i', at: start.add(Duration(seconds: i)));
      }
      buf.keepAllWithin = null;
      buf.add('e10', at: start.add(const Duration(seconds: 10)));
      expect(buf.entries.map((e) => e.entry), ['e8', 'e9', 'e10']);
    });
  });
}
