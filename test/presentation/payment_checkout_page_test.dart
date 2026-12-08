import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_hexy/data/models/payment_checkout_session.dart';
import 'package:mobile_hexy/presentation/view/payment_checkout_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  final session = PaymentCheckoutSession(
    url: Uri.parse(
      'https://paymentaggregatoruat.kbzbank.com/Payment/CheckoutV2?PgTxnId=test',
    ),
    title: 'MPU Payment',
  );

  testWidgets('loads checkout in the WebView without a browser button', (
    tester,
  ) async {
    final controller = Completer<WebViewController>();
    final openedUrls = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutPage(
          session: session,
          controllerFactory: () => controller.future,
          openApp: (url) async {
            openedUrls.add(url);
            return true;
          },
        ),
      ),
    );

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byTooltip('Open checkout in browser'), findsNothing);
    expect(openedUrls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stalled WebView shows a timeout and allows retry', (
    tester,
  ) async {
    final controller = Completer<WebViewController>();
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutPage(
          session: session,
          controllerFactory: () {
            attempts++;
            return controller.future;
          },
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 21));

    expect(find.text('Checkout took too long to load.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();

    expect(attempts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
