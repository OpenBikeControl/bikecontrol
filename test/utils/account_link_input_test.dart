import 'package:bike_control/utils/support/account_link_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an address alone is an email', () {
    expect((classifyAccountLinkInput('  rider@example.com\n') as AccountLinkEmail).email, 'rider@example.com');
  });

  test('six digits, also spaced or dashed, are a code', () {
    for (final text in ['123456', '123 456', '123-456']) {
      expect((classifyAccountLinkInput(text) as AccountLinkCode).code, '123456', reason: text);
    }
  });

  test('anything that reads like a message is not', () {
    for (final text in ['my email is rider@example.com', '12345', '1234567', 'gear 123456 stuck', 'hello']) {
      expect(classifyAccountLinkInput(text), isNull, reason: text);
    }
  });
}
