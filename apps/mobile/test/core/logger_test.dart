import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/logger.dart';

void main() {
  test('redacts phone numbers in common Indian formats', () {
    expect(redact('otp to +919876543210 failed'), 'otp to [phone] failed');
    expect(redact('call 98765 43210 now'), 'call [phone] now');
  });

  test('redacts email addresses and UPI ids', () {
    expect(redact('pay asha.k@okhdfc'), 'pay [address]');
    expect(redact('mail a+b@example.co.in'), 'mail [address]');
  });

  test('keeps ids and short numbers, which are useful when debugging', () {
    const id = '550e8400-e29b-41d4-a716-446655440000';
    expect(redact('intro $id after 48 h'), 'intro $id after 48 h');
  });
}
