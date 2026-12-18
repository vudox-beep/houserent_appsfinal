import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'session_storage.dart';

/// Detects expired / invalid auth sessions and sends the user back to login
/// with a clear message so they know why the app stopped working.
class SessionGuard {
  SessionGuard._();

  static const sessionExpiredMessage =
      'Your session expired. Please log in again.';

  static GoRouter? _router;
  static GlobalKey<ScaffoldMessengerState>? _messengerKey;
  static bool _handling = false;
  static DateTime? _lastHandledAt;

  static void bind({
    required GoRouter router,
    required GlobalKey<ScaffoldMessengerState> messengerKey,
  }) {
    _router = router;
    _messengerKey = messengerKey;
  }

  /// Call on app resume / splash to catch JWT expiry without waiting for an API call.
  static Future<bool> checkStoredSession({bool notifyIfExpired = true}) async {
    final token = await SessionStorage.getToken();
    if (token.isEmpty) return false;

    if (isJwtExpired(token)) {
      if (notifyIfExpired) {
        await handleSessionExpired();
      } else {
        await SessionStorage.clearSession(logLogout: false);
      }
      return false;
    }
    return true;
  }

  static bool isJwtExpired(String token) {
    final exp = jwtExpirySeconds(token);
    if (exp == null) return false;
    // Small clock-skew buffer.
    return exp <= DateTime.now().millisecondsSinceEpoch ~/ 1000;
  }

  static int? jwtExpirySeconds(String token) {
    final payload = decodeJwtPayload(token);
    if (payload == null) return null;
    final exp = payload['exp'];
    if (exp is int) return exp;
    if (exp is num) return exp.toInt();
    if (exp is String) return int.tryParse(exp);
    return null;
  }

  static Map<String, dynamic>? decodeJwtPayload(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      var normalized = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      final mod = normalized.length % 4;
      if (mod == 2) normalized += '==';
      if (mod == 3) normalized += '=';
      final decoded = jsonDecode(utf8.decode(base64.decode(normalized)));
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  static bool looksLikeAuthFailure({
    int? statusCode,
    String? body,
    Object? error,
  }) {
    if (statusCode == 401 || statusCode == 403) return true;

    final chunks = <String>[
      if (body != null) body,
      if (error != null) error.toString(),
    ];

    for (final raw in chunks) {
      final lower = raw.toLowerCase();
      if (lower.contains('invalid or missing token') &&
          !lower.contains('booking token')) {
        return true;
      }
      if (lower.contains('token expired') ||
          lower.contains('jwt expired') ||
          lower.contains('session expired') ||
          lower.contains('not authenticated') ||
          lower.contains('login_required') ||
          lower.contains('please log in') ||
          lower.contains('authorization required') ||
          lower.contains('unauthorized')) {
        return true;
      }

      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final msg = (decoded['message'] ?? decoded['error'] ?? '')
              .toString()
              .toLowerCase();
          final code = (decoded['code'] ?? '').toString().toLowerCase();
          if (code == 'unauthorized' ||
              code == 'token_expired' ||
              code == 'login_required') {
            return true;
          }
          if (msg.contains('token') &&
              (msg.contains('invalid') ||
                  msg.contains('expired') ||
                  msg.contains('missing'))) {
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }

  /// Inspect an HTTP response; if auth failed, clear session and notify once.
  static Future<void> considerResponse(http.Response response) async {
    if (!looksLikeAuthFailure(
      statusCode: response.statusCode,
      body: response.body,
    )) {
      return;
    }
    // Only force logout if we thought we were logged in.
    final token = await SessionStorage.getToken();
    if (token.isEmpty) return;
    await handleSessionExpired();
  }

  static Future<void> considerError(Object error) async {
    if (!looksLikeAuthFailure(error: error)) return;
    final token = await SessionStorage.getToken();
    if (token.isEmpty) return;
    await handleSessionExpired();
  }

  static Future<void> handleSessionExpired() async {
    if (_handling) return;
    final now = DateTime.now();
    if (_lastHandledAt != null &&
        now.difference(_lastHandledAt!) < const Duration(seconds: 4)) {
      return;
    }
    _handling = true;
    _lastHandledAt = now;

    try {
      final prefs = await SharedPreferences.getInstance();
      final hadSession = (await SessionStorage.getToken()).isNotEmpty ||
          (prefs.getString('user_id') ?? '').isNotEmpty ||
          (prefs.getString('role') ?? '').isNotEmpty;

      await SessionStorage.clearSession(logLogout: false);

      if (!hadSession) return;

      final router = _router;
      if (router != null) {
        final path = router.routerDelegate.currentConfiguration.uri.path;
        if (path != '/login') {
          router.go('/login?reason=session_expired');
        }
      }

      // Snackbar after navigation settles.
      scheduleMicrotask(() {
        Future<void>.delayed(const Duration(milliseconds: 350), () {
          final messenger = _messengerKey?.currentState;
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text(sessionExpiredMessage),
                duration: Duration(seconds: 5),
                behavior: SnackBarBehavior.floating,
              ),
            );
        });
      });
    } finally {
      Future<void>.delayed(const Duration(seconds: 2), () {
        _handling = false;
      });
    }
  }
}
