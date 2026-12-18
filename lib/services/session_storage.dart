import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activity_log_service.dart';

/// Secure session helpers. Auth JWT and sensitive values are stored in
/// hardware-backed AES-256-GCM storage (Android Keystore EncryptedSharedPreferences
/// / iOS Keychain bound to this device) and never written to plaintext prefs.
class SessionStorage {
  SessionStorage._();

  static const _tokenKey = 'token';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static bool _migrated = false;

  static Future<void> _migrateFromPrefsIfNeeded() async {
    if (_migrated) return;
    _migrated = true;
    try {
      final existing = await _storage.read(key: _tokenKey);
      if (existing != null && existing.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        if ((prefs.getString(_tokenKey) ?? '').isNotEmpty) {
          await prefs.remove(_tokenKey);
        }
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getString(_tokenKey) ?? '';
      if (legacy.isNotEmpty) {
        await _storage.write(key: _tokenKey, value: legacy);
        await prefs.remove(_tokenKey);
      }
    } catch (_) {
      // Fall through — callers still try secure read / prefs fallback.
    }
  }

  static Future<String> getToken() async {
    await _migrateFromPrefsIfNeeded();
    try {
      final secure = await _storage.read(key: _tokenKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}
    // Temporary fallback if secure storage fails on a device.
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey) ?? '';
  }

  static Future<void> setToken(String token) async {
    final value = token.trim();
    try {
      if (value.isEmpty) {
        await _storage.delete(key: _tokenKey);
      } else {
        await _storage.write(key: _tokenKey, value: value);
      }
    } catch (_) {
      // Never downgrade the auth JWT to plaintext SharedPreferences.
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }

  /// Stores a sensitive value in hardware-backed AES-256-GCM storage.
  static Future<void> setSecureValue(String key, String value) async {
    final trimmed = value.trim();
    try {
      if (trimmed.isEmpty) {
        await _storage.delete(key: key);
      } else {
        await _storage.write(key: key, value: trimmed);
      }
    } catch (_) {}
  }

  /// Reads a sensitive value from hardware-backed AES-256-GCM storage.
  static Future<String> getSecureValue(String key) async {
    try {
      return (await _storage.read(key: key)) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Deletes a sensitive value from hardware-backed AES-256-GCM storage.
  static Future<void> deleteSecureValue(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }

  /// Clears auth token + common identity prefs used across dashboards.
  ///
  /// Set [logLogout] false for automatic session expiry (not a user logout).
  static Future<void> clearSession({bool logLogout = true}) async {
    // Log while the token is still available so admin Activity Logs shows app logout.
    if (logLogout) {
      try {
        await ActivityLogService.logout();
      } catch (_) {}
    }
    try {
      await _storage.delete(key: _tokenKey);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove('role');
    await prefs.remove('user_id');
    await prefs.remove('user_name');
    await prefs.remove('phone');
    await prefs.remove('email');
    await prefs.remove('profile_image');
  }
}
