import 'package:bike_control/widgets/menu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const developerId = '313d60a1-a2f2-4021-a722-458b091a52ee';
  const riderId = '00000000-0000-0000-0000-000000000000';

  group('debugMenuEnabled', () {
    test('debug builds always show it', () {
      expect(debugMenuEnabled(debugBuild: true, userId: null), isTrue);
      expect(debugMenuEnabled(debugBuild: true, userId: riderId), isTrue);
    });

    test('release builds hide it when signed out or for riders', () {
      expect(debugMenuEnabled(debugBuild: false, userId: null), isFalse);
      expect(debugMenuEnabled(debugBuild: false, userId: riderId), isFalse);
    });

    test('release builds show it for the developer account', () {
      expect(debugMenuEnabled(debugBuild: false, userId: developerId), isTrue);
    });
  });
}
