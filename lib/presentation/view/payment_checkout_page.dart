import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobile_hexy/app.dart';
import 'package:mobile_hexy/data/datasources/checkout_remote_data_source.dart';
import 'package:mobile_hexy/data/models/payment_app_link.dart';
import 'package:mobile_hexy/data/models/payment_checkout_session.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PaymentCheckoutPage extends StatefulWidget {
  const PaymentCheckoutPage({
    super.key,
    required this.session,
    this.openApp,
    this.controllerFactory,
  });

  final PaymentCheckoutSession session;
  @visibleForTesting
  final Future<bool> Function(Uri)? openApp;
  @visibleForTesting
  final Future<WebViewController> Function()? controllerFactory;

  @override
  State<PaymentCheckoutPage> createState() => _PaymentCheckoutPageState();
}

class _PaymentCheckoutPageState extends State<PaymentCheckoutPage>
    with WidgetsBindingObserver {
  static const _verificationWindow = Duration(seconds: 30);
  static const _pageTimeout = Duration(seconds: 20);
  WebViewController? _controller;
  Timer? _pageTimer;
  int _attempt = 0;
  bool _pageLoading = true;
  bool _paymentConfirmed = false;
  String? _pageError;
  Uri? _currentPage;
  bool _openingApp = false;
  bool _appOpened = false;
  bool _leftForApp = false;
  bool _checkingPayment = false;
  String? _message;
  Timer? _paymentStatusTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadCheckout());
    });
  }

  @override
  void dispose() {
    _pageTimer?.cancel();
    _paymentStatusTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _isKbzUatOrigin(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'paymentaggregatoruat.kbzbank.com' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty;

  bool _isActive(int attempt) =>
      mounted && attempt == _attempt && !_paymentConfirmed;

  void _showPageError(int attempt, String message) {
    if (!_isActive(attempt)) return;
    _pageTimer?.cancel();
    _attempt++;
    setState(() {
      _pageLoading = false;
      _pageError = message;
    });
  }

  void _startPageTimer(int attempt) {
    _pageTimer?.cancel();
    _pageTimer = Timer(_pageTimeout, () {
      _showPageError(attempt, 'Checkout took too long to load.');
    });
  }

  Future<void> _loadCheckout() async {
    final attempt = ++_attempt;
    setState(() {
      _controller = null;
      _currentPage = null;
      _pageError = null;
      _pageLoading = true;
    });
    _startPageTimer(attempt);
    try {
      final controller =
          await (widget.controllerFactory?.call() ??
              Future.value(WebViewController()));
      if (!_isActive(attempt)) return;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!_isActive(attempt) || _handleCompletion(url)) return;
            _currentPage = Uri.tryParse(url);
            if (!_pageLoading) {
              setState(() => _pageLoading = true);
              _startPageTimer(attempt);
            }
          },
          onPageFinished: (url) {
            if (!_isActive(attempt) || _handleCompletion(url)) return;
            if (Uri.tryParse(url) != _currentPage) return;
            _pageTimer?.cancel();
            setState(() => _pageLoading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) {
              _showPageError(attempt, 'Could not load the checkout page.');
            }
          },
          onHttpError: (error) {
            if (error.request?.uri == _currentPage &&
                (error.response?.statusCode ?? 0) >= 400) {
              _showPageError(attempt, 'The checkout page is unavailable.');
            }
          },
          onNavigationRequest: (request) {
            if (!_isActive(attempt)) return NavigationDecision.prevent;
            if (request.isMainFrame && _handleCompletion(request.url)) {
              return NavigationDecision.prevent;
            }
            final uri = Uri.tryParse(request.url);
            // The payment return link (see AndroidManifest.xml) may also
            // load inside the WebView: treat it as finished and check.
            if (uri != null && PaymentCheckoutSession.isReturnUrl(uri)) {
              _verifyPayment();
              return NavigationDecision.prevent;
            }
            // A WebView does not open app links (kbzpay://, intent://) the
            // way Chrome does, so hand KBZPay links to the KBZPay app here.
            // They may come from an iframe, so isMainFrame is not required.
            // Every web page stays in this WebView: no browser is opened.
            if (uri?.scheme != 'https' && _isKbzUatOrigin(widget.session.url)) {
              final link = KbzPayLink.tryParse(request.url);
              if (link != null) {
                unawaited(_openKbzPayApp(link, controller));
                return NavigationDecision.prevent;
              }
            }
            if (uri?.scheme != 'https') {
              debugPrint('Checkout blocked navigation: ${uri?.scheme}');
            }
            return uri?.scheme == 'https'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      );
      if (!_isActive(attempt)) return;
      setState(() => _controller = controller);
      await controller.loadRequest(widget.session.url);
    } catch (error) {
      debugPrint('Checkout WebView failed: ${error.runtimeType}');
      _showPageError(attempt, 'Could not open the checkout page.');
    }
  }

  bool _handleCompletion(String url) {
    final status = widget.session.completionStatus(url);
    if (status == null) return false;
    _pageTimer?.cancel();
    if (status == PaymentCompletionStatus.success) {
      _verifyPayment();
    } else if (!_checkingPayment) {
      setState(() {
        _pageLoading = false;
        _message = 'The payment was cancelled.';
      });
    }
    return true;
  }

  /// Opens the KBZPay app. If it is not installed, loads the link's web
  /// fallback in this WebView; a browser is never opened.
  Future<void> _openKbzPayApp(
    KbzPayLink link,
    WebViewController controller,
  ) async {
    if (_openingApp || _checkingPayment || _paymentConfirmed) return;
    setState(() {
      _openingApp = true;
      _message = null;
      _leftForApp = false;
    });
    var opened = false;
    try {
      opened =
          await (widget.openApp?.call(link.app) ??
              launchUrl(
                link.app,
                mode: defaultTargetPlatform == TargetPlatform.iOS
                    ? LaunchMode.externalApplication
                    : LaunchMode.externalNonBrowserApplication,
              ));
    } catch (error) {
      debugPrint('KBZPay launch failed: ${error.runtimeType}');
    }
    if (!mounted) return;
    setState(() {
      _openingApp = false;
      _appOpened = opened;
    });
    if (opened) {
      if (_leftForApp &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _verifyPayment();
      }
      return;
    }
    final fallback = link.webFallback;
    if (fallback != null) {
      unawaited(controller.loadRequest(fallback));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not open KBZPay. Install KBZPay or choose another way to pay '
          'on this page.',
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_openingApp && !_appOpened) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftForApp = true;
    } else if (state == AppLifecycleState.resumed &&
        _leftForApp &&
        _appOpened) {
      _verifyPayment();
    }
  }

  void _verifyPayment() {
    if (_checkingPayment || _paymentConfirmed) return;
    _pageTimer?.cancel();
    _leftForApp = false;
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
        _paymentConfirmed = true;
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
    final controller = _controller;
    final message = _message ?? _pageError;
    return Scaffold(
      appBar: AppBar(title: Text(widget.session.title)),
      body: SafeArea(
        child: _checkingPayment || message != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_checkingPayment) ...[
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        const Text('Checking payment status…'),
                      ] else ...[
                        Text(message!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _message == null
                              ? _loadCheckout
                              : _verifyPayment,
                          child: Text(
                            _message == null
                                ? 'Try again'
                                : 'Check payment status',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  if (_pageLoading) const LinearProgressIndicator(),
                  if (controller != null)
                    Expanded(child: WebViewWidget(controller: controller)),
                ],
              ),
      ),
    );
  }
}
