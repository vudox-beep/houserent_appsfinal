import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'session_storage.dart';

/// Sends mobile-app activity to the admin Activity Logs page (source: mobile_app).
class ActivityLogService {
  ActivityLogService._();

  static String? _lastPage;
  static DateTime? _lastPageAt;
  static const _pageThrottle = Duration(seconds: 90);

  static const _screenLabels = <String, String>{
    '/': 'Splash',
    '/welcome': 'Welcome',
    '/home': 'Home',
    '/login': 'Login',
    '/register': 'Register',
    '/tenant-dashboard': 'Tenant dashboard',
    '/dealer-dashboard': 'Dealer dashboard',
    '/driver-dashboard': 'Driver dashboard',
    '/rent-savings': 'Rent Savings',
    '/tenant-rent-support': 'Rent support',
    '/moving': 'Moving marketplace',
    '/notifications': 'Notifications',
    '/tenant-requests': 'Tenant requests',
    '/search-results': 'Search results',
    '/near-me': 'Near me map',
    '/video-walkthroughs': 'Video walkthroughs',
    '/rental-leases': 'Rental leases',
    '/property': 'Property details',
  };

  static String _labelFor(String path) {
    if (_screenLabels.containsKey(path)) return _screenLabels[path]!;
    if (path.startsWith('/property/')) return 'Property details';
    if (path.startsWith('/tenant-rent-support/')) return 'Rent support chat';
    return path.replaceFirst(RegExp(r'^/'), '').replaceAll('-', ' ');
  }

  /// Activity event for admin logs. Never throws to UI.
  /// Set [wait] true when the auth token will be cleared right after (logout).
  static Future<void> log(
    String action, {
    String? description,
    String? screen,
    bool wait = false,
  }) async {
    try {
      final token = await SessionStorage.getToken();
      if (token.isEmpty) return;

      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('user_name') ?? 'User';
      final role = prefs.getString('role') ?? 'user';
      final roleLabel = role == 'user' ? 'tenant' : role;
      final path = (screen ?? '').trim();
      final label = path.isEmpty ? 'App' : _labelFor(path);

      final desc = (description == null || description.trim().isEmpty)
          ? (action == 'page_view'
                ? '$name ($roleLabel) opened $label in the mobile app'
                : action == 'logout'
                    ? '$name logged out of the mobile app'
                    : '$name performed $action in the mobile app')
          : description.trim();

      final request = http
          .post(
            Uri.parse('${ApiService.baseUrl}/activity_log.php'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'action': action,
              'description': desc,
              if (path.isNotEmpty) 'screen': path,
            }),
          )
          .timeout(const Duration(seconds: 4));

      if (wait) {
        await request;
      } else {
        unawaited(request);
      }
    } catch (_) {
      // Logging must never break the app.
    }
  }

  static Future<void> pageView(String path) async {
    final normalized = path.trim().isEmpty ? '/' : path.trim();
    // Skip noisy auth/splash screens.
    if (normalized == '/' ||
        normalized == '/login' ||
        normalized == '/welcome' ||
        normalized == '/splash') {
      return;
    }
    final now = DateTime.now();
    if (_lastPage == normalized &&
        _lastPageAt != null &&
        now.difference(_lastPageAt!) < _pageThrottle) {
      return;
    }
    _lastPage = normalized;
    _lastPageAt = now;
    await log('page_view', screen: normalized);
  }

  static Future<void> logout() async {
    await log(
      'logout',
      screen: '/login',
      wait: true,
    );
  }

  static Future<void> depositStarted({required double amount}) async {
    await log(
      'deposit',
      description: 'Started Rent Savings deposit of K${amount.toStringAsFixed(2)} in the mobile app',
      screen: '/rent-savings',
    );
  }

  static Future<void> paymentOpened({required String screen}) async {
    await log(
      'payment',
      description: 'Opened payment checkout in the mobile app',
      screen: screen,
    );
  }
}
