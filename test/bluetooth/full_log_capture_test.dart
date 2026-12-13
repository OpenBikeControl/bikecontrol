import 'package:bike_control/bluetooth/connection.dart';
import 'package:bike_control/utils/developer_account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/utils/shared.dart';
import 'package:prop/utils/trace_sampler.dart';

/// The developer account sends a support bundle the moment something feels
/// off on a ride, so it keeps every log line of the last three minutes
/// instead of the newest sampled ones.
void main() {
  const developerId = '313d60a1-a2f2-4021-a722-458b091a52ee';
  const riderId = '00000000-0000-0000-0000-000000000000';

  tearDown(() => TraceSampler.keepEverything = false);

  test('only the developer account is one', () {
    expect(isDeveloperAccount(developerId), isTrue);
    expect(isDeveloperAccount(riderId), isFalse);
    expect(isDeveloperAccount(null), isFalse);
  });

  test('full capture turns sampling off and keeps every trace line of the last three minutes', () {
    final connection = Connection();
    connection.startLogCapture();
    connection.setFullLogCapture(true);

    expect(TraceSampler.keepEverything, isTrue);
    for (var i = 0; i < 5000; i++) {
      Logger.trace(() => 'trainer> frame $i');
    }
    expect(
      connection.lastTraceEntries.length,
      greaterThanOrEqualTo(5000),
      reason: 'all of it is younger than three minutes, so none is dropped',
    );

    connection.setFullLogCapture(false);
    expect(TraceSampler.keepEverything, isFalse);
    Logger.trace(() => 'trainer> one more');
    expect(connection.lastTraceEntries, hasLength(2000));
  });
}
