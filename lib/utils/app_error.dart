import 'dart:async';
import 'dart:io';

class AppError {
  static const String networkErrorMessage =
      'Network error. Please check your connection and try again.';

  static bool _containsApiOrUrl(String text) {
    final lower = text.toLowerCase();
    return lower.contains('http://') ||
        lower.contains('https://') ||
        lower.contains('houseforrent.site') ||
        lower.contains('php_backend') ||
        lower.contains('/api/') ||
        lower.contains('.php') ||
        lower.contains('uri=') ||
        lower.contains('uri =');
  }

  static bool isNetworkError(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is HttpException) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('socketexception') ||
        msg.contains('clientexception') ||
        msg.contains('handshakeexception') ||
        msg.contains('httpexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('no address associated with hostname') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection refused') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('connection abort') ||
        msg.contains('broken pipe') ||
        msg.contains('timed out') ||
        msg.contains('timeout') ||
        msg.contains('failed to fetch') ||
        msg.contains('xmlhttprequest') ||
        msg.contains('errno =') ||
        msg.contains('network') ||
        _containsApiOrUrl(msg);
  }

  static String userMessage(
    Object error, {
    String fallback = networkErrorMessage,
  }) {
    if (isNetworkError(error)) {
      return networkErrorMessage;
    }

    final apiMessage = _apiMessage(error);
    if (apiMessage != null) {
      return sanitizePublicText(apiMessage, fallback: fallback);
    }

    final msg = error.toString().toLowerCase();
    if (msg.contains('login_required') ||
        msg.contains('please log in') ||
        msg.contains('not authenticated') ||
        (msg.contains('invalid or missing token') &&
            !msg.contains('booking token'))) {
      return 'Your session expired. Please log in again.';
    }
    if (msg.contains('unauthorized') || msg.contains('forbidden')) {
      return 'Your session expired. Please log in again.';
    }

    return sanitizePublicText(fallback, fallback: networkErrorMessage);
  }

  static String? _apiMessage(Object error) {
    final raw = error.toString();
    final message = raw.startsWith('Exception: ')
        ? raw.substring('Exception: '.length).trim()
        : raw.trim();
    if (message.isEmpty) return null;

    if (_containsApiOrUrl(message)) {
      return networkErrorMessage;
    }

    final lower = message.toLowerCase();
    if (lower.contains('sqlstate') ||
        lower.contains('sqlite') ||
        lower.contains('no such table') ||
        lower.contains('database is not configured')) {
      return 'Service is temporarily unavailable. Please try again shortly.';
    }

    if (lower.contains('formatexception') ||
        lower.contains('unexpected character') ||
        lower.contains('server error:') ||
        lower.contains('http 5') ||
        lower.contains('http 404') ||
        lower.contains('failed to connect')) {
      return networkErrorMessage;
    }

    if (lower.contains('add pickup') ||
        lower.contains('choose today') ||
        lower.contains('fare must be at least') ||
        lower.contains('contact phone') ||
        lower.contains('account type') ||
        lower.contains('not available for your account')) {
      return sanitizePublicText(message, fallback: networkErrorMessage);
    }

    if (message.length <= 180 &&
        !lower.contains('exception') &&
        !lower.contains('stacktrace')) {
      return sanitizePublicText(message, fallback: networkErrorMessage);
    }

    return null;
  }

  /// Strip API URLs, domains, and server paths so they never appear in the Flutter UI.
  static String sanitizePublicText(
    String raw, {
    String fallback = networkErrorMessage,
  }) {
    var text = raw.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    if (text.isEmpty) return fallback;

    if (_containsApiOrUrl(text)) {
      return networkErrorMessage;
    }

    final lowerRaw = text.toLowerCase();
    if (lowerRaw.contains('socketexception') ||
        lowerRaw.contains('clientexception') ||
        lowerRaw.contains('handshakeexception') ||
        lowerRaw.contains('formatexception') ||
        lowerRaw.contains('stacktrace')) {
      return networkErrorMessage;
    }

    text = text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return text.isEmpty ? fallback : text;
  }
}
