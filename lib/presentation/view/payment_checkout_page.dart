import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobile_hexy/app.dart';
import 'package:mobile_hexy/data/datasources/checkout_remote_data_source.dart';
import 'package:mobile_hexy/data/models/payment_checkout_session.dart';
import 'package:url_launcher/url_launcher.dart';

class PaymentCheckoutPage extends StatefulWidget {
  const PaymentCheckoutPage({
    super.key,
    required this.session,
    this.openBrowser,
  });

  final PaymentCheckoutSession session;
  @visibleForTesting
  final Future<bool> Function(Uri)? openBrowser;

  @override
  State<PaymentCheckoutPage> createState() => _PaymentCheckoutPageState();
}

class _PaymentCheckoutPageState extends State<PaymentCheckoutPage>
    with WidgetsBindingObserver {
  static const _verificationWindow = Duration(seconds: 30);
  bool _openingBrowser = false;
  bool _browserOpened = false;
  bool _leftForBrowser = false;
  bool _checkingPayment = false;
  String? _message;
  Timer? _paymentStatusTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openCheckout());
    });
  }

  @override
  void dispose() {
    _paymentStatusTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _openCheckout() async {
    if (_openingBrowser || _browserOpened || _checkingPayment) return;
    setState(() {
      _openingBrowser = true;
      _message = null;
      _leftForBrowser = false;
    });
    var opened = false;
    try {
      final url = widget.session.url;
      opened =
          await (widget.openBrowser?.call(url) ??
              launchUrl(url, mode: LaunchMode.externalApplication));
    } catch (error) {
      debugPrint('External checkout launch failed: ${error.runtimeType}');
    }
    if (!mounted) return;
    setState(() {
      _openingBrowser = false;
      _browserOpened = opened;
      _message = opened
          ? 'Complete payment in your browser, then return to the app.'
          : 'Could not open checkout in the browser.';
    });
    if (opened &&
        _leftForBrowser &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _verifyPayment();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_openingBrowser && !_browserOpened) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftForBrowser = true;
    } else if (state == AppLifecycleState.resumed &&
        _leftForBrowser &&
        _browserOpened) {
      _verifyPayment();
    }
  }

  void _verifyPayment() {
    if (_checkingPayment) return;
    _leftForBrowser = false;
    setState(() => _checkingPayment = true);
    unawaited(_checkPaymentStatus(DateTime.now().add(_verificationWindow)));
  }

  Future<void> _checkPaymentStatus(DateTime deadline) async {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      setState(() {
        _checkingPayment = false;
        _message = 'Payment is still unconfirmed. You can check again.';
      });
      return;
    }

    try {
      final payment = await Get.find<CheckoutRemoteDataSource>()
          .fetchPaymentStatus(widget.session.orderDetails)
          .timeout(remaining);
      if (!mounted) return;
      final status = payment['status']?.toString().trim().toLowerCase();
      if (const {'paid', 'success', 'succeeded', 'done'}.contains(status)) {
        Get.offNamed<dynamic>(
          AppRoutes.paymentSuccess,
          arguments: {...widget.session.orderDetails, ...payment},
        );
        return;
      }
      final terminalMessage = switch (status) {
        'failed' || 'error' => 'The payment failed.',
        'cancelled' || 'canceled' => 'The payment was cancelled.',
        'expired' => 'The payment session expired.',
        _ => null,
      };
      if (terminalMessage != null) {
        setState(() {
          _checkingPayment = false;
          _message = terminalMessage;
        });
        return;
      }
    } catch (error) {
      debugPrint('Payment status check failed: ${error.runtimeType}');
    }

    if (!mounted) return;
    _paymentStatusTimer = Timer(
      const Duration(seconds: 1),
      () => _checkPaymentStatus(deadline),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _openingBrowser || _checkingPayment;
    return Scaffold(
      appBar: AppBar(title: Text(widget.session.title)),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                ],
                Text(
                  _checkingPayment
                      ? 'Checking payment status…'
                      : _message ?? 'Opening checkout in your browser…',
                  textAlign: TextAlign.center,
                ),
                if (!busy && _message != null) ...[
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _browserOpened ? _verifyPayment : _openCheckout,
                    child: Text(
                      _browserOpened ? 'Check payment status' : 'Open browser',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
