import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Payment checkout WebView. Success is only accepted from our deep link /
/// allowlisted hosts — callers should still confirm paid status with the API.
class DealerPaymentWebviewScreen extends StatefulWidget {
  final String url;

  const DealerPaymentWebviewScreen({super.key, required this.url});

  @override
  State<DealerPaymentWebviewScreen> createState() =>
      _DealerPaymentWebviewScreenState();
}

class _DealerPaymentWebviewScreenState
    extends State<DealerPaymentWebviewScreen> {
  late final WebViewController _controller;
  bool _isLoading = true;
  String? _loadError;
  bool _closing = false;
  bool _paid = false;

  static const _allowedHosts = <String>{
    'houseforrent.site',
    'www.houseforrent.site',
    'pay.lenco.co',
    'api.lenco.co',
    'checkout.lenco.co',
  };

  bool _isAllowedHost(String? host) {
    if (host == null || host.isEmpty) return false;
    final h = host.toLowerCase();
    if (_allowedHosts.contains(h)) return true;
    return h.endsWith('.lenco.co') || h.endsWith('.houseforrent.site');
  }

  /// Website auth pages must never open inside the payment WebView — that looks
  /// like the app logged the user out.
  bool _isSiteAuthPage(Uri uri) {
    final path = uri.path.toLowerCase();
    final file = path.split('/').last;
    return path.contains('/login') ||
        path.contains('/logout') ||
        path.contains('/register') ||
        path.contains('/forgot') ||
        file == 'login.php' ||
        file == 'logout.php' ||
        file == 'register.php' ||
        file == 'forgot_password.php';
  }

  bool _isPaymentSuccessDeepLink(Uri uri) =>
      uri.scheme == 'houserent' && uri.host == 'payment-success';

  void _close({required bool paid}) {
    if (_closing || !mounted) return;
    _closing = true;
    _paid = _paid || paid;
    Navigator.of(context).pop(_paid);
  }

  void _markPaidAndClose() {
    _paid = true;
    _close(paid: true);
  }

  Future<void> _handleBack() async {
    if (_paid) {
      _close(paid: true);
      return;
    }
    try {
      if (await _controller.canGoBack()) {
        await _controller.goBack();
        return;
      }
    } catch (_) {}
    _close(paid: false);
  }

  @override
  void initState() {
    super.initState();
    final loadUrl = _normalizePayUrl(widget.url);

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;

            if (_isPaymentSuccessDeepLink(uri)) {
              _markPaidAndClose();
              return NavigationDecision.prevent;
            }

            if (uri.scheme == 'https' || uri.scheme == 'http') {
              if (!_isAllowedHost(uri.host)) {
                return NavigationDecision.prevent;
              }
              // Never show site login/logout inside checkout.
              if (_isSiteAuthPage(uri)) {
                _close(paid: _paid);
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            }

            // Block other custom schemes / intent URLs.
            return NavigationDecision.prevent;
          },
          onPageStarted: (String url) {
            if (mounted) {
              setState(() {
                _isLoading = true;
                _loadError = null;
              });
            }
          },
          onPageFinished: (String url) {
            if (mounted) setState(() => _isLoading = false);
            final uri = Uri.tryParse(url);
            if (uri != null && _isPaymentSuccessDeepLink(uri)) {
              _markPaidAndClose();
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _isLoading = false;
                _loadError = error.description;
              });
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(loadUrl));

    Future<void>.delayed(const Duration(seconds: 20), () {
      if (mounted && _isLoading) setState(() => _isLoading = false);
    });
  }

  /// Host rewrites `*.php` → extensionless (301). WebView can get stuck on that.
  String _normalizePayUrl(String raw) {
    final uri = Uri.parse(raw);
    var path = uri.path;
    if (path.endsWith('.php')) {
      path = path.substring(0, path.length - 4);
    }
    return uri.replace(path: path).toString();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Complete Payment'),
          backgroundColor: colors.surface,
          foregroundColor: colors.onSurface,
          surfaceTintColor: Colors.transparent,
          elevation: 1,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back',
            onPressed: _handleBack,
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Close',
              onPressed: () => _close(paid: _paid),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _loadError = null;
                });
                _controller.reload();
              },
            ),
          ],
        ),
        body: Stack(
          children: [
            WebViewWidget(controller: _controller),
            if (_isLoading)
              ColoredBox(
                color: colors.surface,
                child: const Center(
                  child: CircularProgressIndicator(color: Color(0xFFFFC107)),
                ),
              ),
            if (_loadError != null && !_isLoading)
              ColoredBox(
                color: colors.surface,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.wifi_off_rounded, size: 42),
                        const SizedBox(height: 12),
                        Text(
                          'Could not open payment page.\n$_loadError',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () {
                            setState(() {
                              _isLoading = true;
                              _loadError = null;
                            });
                            _controller.loadRequest(
                              Uri.parse(_normalizePayUrl(widget.url)),
                            );
                          },
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          onPressed: () => _close(paid: _paid),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
