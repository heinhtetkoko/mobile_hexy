/// A KBZPay app link that the checkout page sent.
class KbzPayLink {
  const KbzPayLink({required this.app, this.webFallback});

  /// The `kbzpay://` or `kbzpayuat://` link that opens the KBZPay app.
  final Uri app;

  /// An https page to load in the checkout WebView when KBZPay is not
  /// installed, taken from an intent URL's `S.browser_fallback_url`.
  final Uri? webFallback;

  /// Reads the KBZPay link in [url], or returns null for any other link, so
  /// the checkout page cannot launch apps other than KBZPay.
  ///
  /// A WebView does not open app links by itself the way Chrome does, so the
  /// checkout page must handle them. On Android the KBZ page may send either
  /// a plain `kbzpay://...` link or an Android intent URL such as
  /// `intent://pay?x=1#Intent;scheme=kbzpay;package=com.example;end`, which
  /// no app can open as is: it is rebuilt as `kbzpay://pay?x=1`.
  static KbzPayLink? tryParse(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (_appSchemes.contains(scheme)) return KbzPayLink(app: uri);
    if (scheme != 'intent') return null;

    final marker = url.indexOf('#Intent;');
    if (marker < 0) return null;
    final params = <String, String>{};
    for (final part in url.substring(marker + '#Intent;'.length).split(';')) {
      if (part == 'end') break;
      final eq = part.indexOf('=');
      if (eq > 0) params[part.substring(0, eq)] = part.substring(eq + 1);
    }

    final target = params['scheme']?.toLowerCase();
    if (target == null || !_appSchemes.contains(target)) return null;
    final app = Uri.tryParse(
      '$target:${url.substring('intent:'.length, marker)}',
    );
    if (app == null) return null;

    Uri? fallback;
    try {
      fallback = Uri.tryParse(
        Uri.decodeComponent(params['S.browser_fallback_url'] ?? ''),
      );
    } on ArgumentError {
      fallback = null;
    }
    return KbzPayLink(
      app: app,
      webFallback:
          fallback != null && fallback.scheme == 'https' && fallback.host != ''
          ? fallback
          : null,
    );
  }

  static const _appSchemes = {'kbzpay', 'kbzpayuat'};
}
