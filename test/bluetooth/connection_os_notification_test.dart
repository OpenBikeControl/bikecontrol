import 'package:bike_control/bluetooth/connection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('notifiesConnectionChange', () {
    test('the first connect of a session stays quiet', () {
      expect(notifiesConnectionChange(connected: true, connectedBeforeThisSession: false), isFalse);
    });

    test('a reconnect after a drop is announced', () {
      expect(notifiesConnectionChange(connected: true, connectedBeforeThisSession: true), isTrue);
    });

    test('a disconnect is announced', () {
      expect(notifiesConnectionChange(connected: false, connectedBeforeThisSession: true), isTrue);
    });
  });
}
