import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'neon_api.dart';

/// Persists the Neon session so the app can restore the signed-in role
/// across restarts. On web the cookie value itself is managed by the
/// browser (HttpOnly); [active] records that a sign-in succeeded, and
/// the cached profile lets the app open offline.
///
/// On native platforms the session cookie -- a live credential -- is
/// kept in the OS secure storage (Android Keystore / iOS Keychain /
/// platform equivalent) instead of plaintext SharedPreferences.
/// Cookies persisted by older versions in SharedPreferences are
/// migrated on first load and removed from prefs. If secure storage is
/// unavailable (e.g. a test environment without the plugin), reads
/// fall back to the legacy prefs value so nothing hard-fails.
class NeonSessionStore {
  const NeonSessionStore._();

  static const _cookieKey = 'neon_cookie';
  static const _activeKey = 'neon_session_active';
  static const _profileKey = 'neon_profile_json';
  static const _secure = FlutterSecureStorage();

  static Future<String?> _readSecureCookie() async {
    if (kIsWeb) return null;
    try {
      return await _secure.read(key: _cookieKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeSecureCookie(String cookie) async {
    if (kIsWeb) return;
    try {
      await _secure.write(key: _cookieKey, value: cookie);
    } catch (_) {
      // Best effort: prefs fallback in load() keeps the session usable
      // on platforms without a secure-storage backend.
    }
  }

  static Future<void> _deleteSecureCookie() async {
    if (kIsWeb) return;
    try {
      await _secure.delete(key: _cookieKey);
    } catch (_) {}
  }

  static Future<void> save({
    required NeonApi api,
    required NeonSession session,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_activeKey, true);
    final cookie = api.cookie;
    if (cookie != null && cookie.isNotEmpty) {
      if (kIsWeb) {
        await prefs.setString(_cookieKey, cookie);
      } else {
        await _writeSecureCookie(cookie);
        await prefs.remove(_cookieKey);
      }
    } else {
      // Never keep a previous identity's persisted cookie when the new
      // session has none (e.g. cookie capture failed): restoring it
      // after a role switch would resurrect the wrong session.
      await _deleteSecureCookie();
      await prefs.remove(_cookieKey);
    }
    await prefs.setString(_profileKey, jsonEncode(session.toJson()));
  }

  static Future<({bool active, String? cookie, NeonSession? cached})>
      load() async {
    final prefs = await SharedPreferences.getInstance();
    var cookie = await _readSecureCookie();
    final legacyCookie = prefs.getString(_cookieKey);
    if (cookie == null && legacyCookie != null && legacyCookie.isNotEmpty) {
      // Pre-secure-storage installs (or a platform without one): use the
      // legacy value and migrate it into secure storage right away.
      cookie = legacyCookie;
      if (!kIsWeb) {
        await _writeSecureCookie(cookie);
        await prefs.remove(_cookieKey);
      }
    }
    final active =
        prefs.getBool(_activeKey) ?? (cookie != null && cookie.isNotEmpty);
    NeonSession? cached;
    final raw = prefs.getString(_profileKey);
    if (raw != null) {
      try {
        cached = NeonSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        cached = null;
      }
    }
    return (active: active, cookie: cookie, cached: cached);
  }

  static Future<void> updateCookie(String cookie) async {
    if (cookie.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_activeKey) == true) {
        if (kIsWeb) {
          await prefs.setString(_cookieKey, cookie);
        } else {
          await _writeSecureCookie(cookie);
          await prefs.remove(_cookieKey);
        }
      }
    } catch (_) {}
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await _deleteSecureCookie();
    await prefs.remove(_cookieKey);
    await prefs.remove(_activeKey);
    await prefs.remove(_profileKey);
  }
}
