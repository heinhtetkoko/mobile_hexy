import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_hexy/data/models/payment_app_link.dart';

void main() {
  test('reads a plain KBZPay link', () {
    final link = KbzPayLink.tryParse('kbzpayuat://pay?orderId=1');
    expect(link?.app, Uri.parse('kbzpayuat://pay?orderId=1'));
    expect(link?.webFallback, isNull);
  });

  test('rebuilds an Android intent URL and keeps its web fallback', () {
    final link = KbzPayLink.tryParse(
      'intent://pay?orderId=1&sign=a%2Bb#Intent;scheme=kbzpay;'
      'package=com.kbzbank.kpaycustomer;'
      'S.browser_fallback_url=https%3A%2F%2Fexample.com%2Fpay%3Fid%3D1;end',
    );
    expect(link?.app, Uri.parse('kbzpay://pay?orderId=1&sign=a%2Bb'));
    expect(link?.webFallback, Uri.parse('https://example.com/pay?id=1'));
  });

  test('ignores links to other apps and non-https fallbacks', () {
    expect(KbzPayLink.tryParse('intent://x#Intent;scheme=sms;end'), isNull);
    expect(KbzPayLink.tryParse('tel:123'), isNull);
    expect(KbzPayLink.tryParse('https://example.com'), isNull);
    final link = KbzPayLink.tryParse(
      'intent://pay#Intent;scheme=kbzpay;'
      'S.browser_fallback_url=javascript%3Aalert(1);end',
    );
    expect(link?.app, Uri.parse('kbzpay://pay'));
    expect(link?.webFallback, isNull);
  });
}
