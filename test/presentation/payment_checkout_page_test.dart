import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_hexy/data/models/payment_checkout_session.dart';
import 'package:mobile_hexy/presentation/view/payment_checkout_page.dart';

void main() {
  final session = PaymentCheckoutSession(
    url: Uri.parse(
      'https://paymentaggregatoruat.kbzbank.com/Payment/CheckoutV2?PgTxnId=test',
    ),
    title: 'MPU Payment',
  );

  testWidgets('opens the original checkout URL when the page renders', (
    tester,
  ) async {
    final openedUrls = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutPage(
          session: session,
          openBrowser: (url) async {
            openedUrls.add(url);
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    expect(openedUrls, [session.url]);
    expect(find.text('Check payment status'), findsOneWidget);
  });

  testWidgets('offers a browser retry when the launch fails', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutPage(
          session: session,
          openBrowser: (_) async => ++attempts > 1,
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text('Could not open checkout in the browser.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open browser'));
    await tester.pump();

    expect(attempts, 2);
    expect(find.text('Check payment status'), findsOneWidget);
  });
}
