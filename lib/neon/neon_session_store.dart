import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'neon_api.dart';

/// Persists the Neon session (cookie + cached profile) so the app can
/// restore the signed-in role across restarts. On web the cookie value
/// itself is managed by the browser; [active] records that a sign-in
/// succeeded, and the cached profile lets the app open offline.
class NeonSessionStore {
  const NeonSessionStore._();

  static const _cookieKey = 'neon_cookie';
  static const _activeKey = 'neon_session_active';
  static const _profileKey = 'neon_profile_json';

  static Future<void> save({
    required NeonApi api,
    required NeonSession session,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_activeKey, true);
    final cookie = api.cookie;
    if (cookie != null && cookie.isNotEmpty) {
      await prefs.setString(_cookieKey, cookie);
    } else {
      // Never keep a previous identity's persisted cookie when the new
      // session has none (e.g. cookie capture failed): restoring it
      // after a role switch would resurrect the wrong session.
      await prefs.remove(_cookieKey);
    }
    await prefs.setString(_profileKey, jsonEncode(session.toJson()));
  }

  static Future<({bool active, String? cookie, NeonSession? cached})>
      load() async {
    final prefs = await SharedPreferences.getInstance();
    final cookie = prefs.getString(_cookieKey);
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
        await prefs.setString(_cookieKey, cookie);
      }
    } catch (_) {}
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cookieKey);
    await prefs.remove(_activeKey);
    await prefs.remove(_profileKey);
  }
}
