import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_hexy/data/models/payment_checkout_session.dart';

void main() {
  test('recognises only the payment return link', () {
    expect(
      PaymentCheckoutSession.isReturnUrl(
        Uri.parse('hexcy://payment/return?status=success'),
      ),
      isTrue,
    );
    expect(
      PaymentCheckoutSession.isReturnUrl(Uri.parse('hexcy://payment/other')),
      isFalse,
    );
    expect(
      PaymentCheckoutSession.isReturnUrl(Uri.parse('https://payment/return')),
      isFalse,
    );
  });
}
