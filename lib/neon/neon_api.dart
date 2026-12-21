import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/userrole.dart';
import 'neon_config.dart';
import 'neon_http_client.dart';

class NeonApiException implements Exception {
  final int statusCode;
  final String message;
  const NeonApiException(this.statusCode, this.message);
  @override
  String toString() => 'NeonApiException($statusCode): $message';
}

/// Authenticated shop identity returned by the Function's `/profile`.
class NeonSession {
  final String userId;
  final String email;
  final String? displayName;
  final UserRole role;
  final String shopId;
  const NeonSession({
    required this.userId,
    required this.email,
    this.displayName,
    required this.role,
    required this.shopId,
  });

  factory NeonSession.fromProfile(Map<String, dynamic> profile) => NeonSession(
        userId: profile['userId'] as String,
        email: profile['email'] as String,
        displayName: profile['displayName'] as String?,
        role: switch (profile['role']) {
          'attendant' => UserRole.attendant,
          'admin' => UserRole.admin,
          _ => UserRole.owner,
        },
        shopId: profile['shopId'] as String,
      );

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'email': email,
        'displayName': displayName,
        'role': role.name,
        'shopId': shopId,
      };

  factory NeonSession.fromJson(Map<String, dynamic> json) =>
      NeonSession.fromProfile(json);
}

/// Client for Neon Auth (Managed Better Auth REST endpoints under
/// [NeonConfig.authBaseUrl]) and the Neon Function API
/// ([NeonConfig.apiBaseUrl], see `src/index.ts`).
///
/// One instance is kept for the app's lifetime: it captures the session
/// cookie from auth responses and replays it on later requests (on mobile
/// the cookie can also be persisted via NeonSessionStore; on web the
/// credentialed browser client keeps it). The Function verifies the
/// short-lived JWT minted by [fetchToken] against the branch JWKS and
/// owns all Postgres access -- credentials never reach this client.
class NeonApi {
  NeonApi() : _client = createHttpClient(credentialed: true);

  final http.Client _client;
  String? cookie;

  static const _timeout = Duration(seconds: 20);

  Uri _authUri(String path) => Uri.parse('${NeonConfig.authBaseUrl}$path');
  Uri _apiUri(String path) => Uri.parse('${NeonConfig.apiBaseUrl}$path');

  void _captureCookie(http.Response response) {
    final header = response.headers['set-cookie'];
    if (header == null || header.isEmpty) return;
    final match = RegExp(
      r'(__Secure-neon-auth\.session_token=[^;,]+|[^=;,]*session[^=;,]*=[^;,]+)',
    ).firstMatch(header);
    cookie = match?.group(1) ?? cookie;
  }

  Map<String, String> _headers({bool json = false, String? bearer}) {
    return {
      if (json) 'Content-Type': 'application/json',
      if (bearer != null) 'Authorization': 'Bearer $bearer',
      if (!kIsWeb && cookie != null) 'Cookie': cookie!,
    };
  }

  Future<http.Response> _send(
      Future<http.Response> Function(http.Client) send) async {
    final response = await send(_client).timeout(_timeout);
    _captureCookie(response);
    return response;
  }

  Map<String, dynamic> _decode(http.Response response) {
    final body = response.body.isEmpty ? '{}' : response.body;
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw NeonApiException(response.statusCode, 'unexpected response body');
  }

  NeonApiException _errorFor(http.Response response) {
    var message = 'HTTP ${response.statusCode}';
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        message =
            (decoded['message'] ?? decoded['error'] ?? message).toString();
      }
    } catch (_) {
      // Keep the generic HTTP message.
    }
    return NeonApiException(response.statusCode, message);
  }

  Map<String, dynamic> _ok(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _decode(response);
    }
    throw _errorFor(response);
  }

  /// Liveness probe for the Function + Postgres (`GET /health`).
  /// Returns false instead of throwing so callers stay offline-friendly.
  Future<bool> health() async {
    if (!NeonConfig.isConfigured) return false;
    try {
      final response = await _send((client) => client.get(_apiUri('/health')));
      return response.statusCode == 200 && _decode(response)['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Creates an account directly with Neon Auth. Returns `{token, user}`.
  /// Prefer [registerOwner] for owner accounts: it is allowlist-gated
  /// server-side by the Function.
  Future<Map<String, dynamic>> signUp(
      String name, String email, String password) async {
    final response = await _send((client) => client.post(
          _authUri('/sign-up/email'),
          headers: _headers(json: true),
          body:
              jsonEncode({'name': name, 'email': email, 'password': password}),
        ));
    return _ok(response);
  }

  /// Signs in with email/password and captures the session cookie.
  /// Returns the decoded `{token, user}` body.
  Future<Map<String, dynamic>> signIn(String email, String password) async {
    final response = await _send((client) => client.post(
          _authUri('/sign-in/email'),
          headers: _headers(json: true),
          body: jsonEncode({'email': email, 'password': password}),
        ));
    return _ok(response);
  }

  /// Ends the current Neon Auth session (best effort) and drops the cookie.
  Future<void> signOut() async {
    try {
      await _send((client) => client.post(
            _authUri('/sign-out'),
            headers: _headers(json: true),
            body: '{}',
          ));
    } catch (_) {
      // Local sign-out proceeds regardless of network state.
    } finally {
      cookie = null;
    }
  }

  /// Mints a short-lived JWT for the signed-in session (`GET /token`).
  Future<String> fetchToken() async {
    final response =
        await _send((client) => client.get(_authUri('/token'), headers: _headers()));
    final token = _ok(response)['token'];
    if (token is String && token.isNotEmpty) return token;
    throw const NeonApiException(0, 'token missing from response');
  }

  /// Registers a new shop-owner account through the Function. The
  /// Function only permits development-allowlisted emails
  /// (`OWNER_ALLOWLIST`), creates the Neon Auth user server-side, and
  /// assigns the owner role + a new shop_id. Returns
  /// `{userId, email, role, shopId}`; call [signIn] afterwards.
  Future<Map<String, dynamic>> registerOwner(
      String name, String email, String password) async {
    final response = await _send((client) => client.post(
          _apiUri('/auth/register-owner'),
          headers: _headers(json: true),
          body:
              jsonEncode({'name': name, 'email': email, 'password': password}),
        ));
    return _ok(response);
  }

  /// Creates an attendant account in the signed-in owner's shop.
  /// Requires a JWT whose profile role is owner (enforced server-side).
  Future<Map<String, dynamic>> createAttendant(
      String token, String name, String email, String password) async {
    final response = await _send((client) => client.post(
          _apiUri('/attendants'),
          headers: _headers(json: true, bearer: token),
          body:
              jsonEncode({'name': name, 'email': email, 'password': password}),
        ));
    return _ok(response);
  }

  /// Lists attendants in the signed-in owner's shop.
  Future<List<Map<String, dynamic>>> listAttendants(String token) async {
    final response = await _send((client) => client.get(
          _apiUri('/attendants'),
          headers: _headers(bearer: token),
        ));
    final list = _ok(response)['attendants'];
    if (list is List) {
      return list.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  /// Fetches the app profile (role, shop) for a JWT minted by [fetchToken].
  Future<Map<String, dynamic>> getProfile(String token) async {
    final response = await _send((client) => client.get(
          _apiUri('/profile'),
          headers: _headers(bearer: token),
        ));
    return _ok(response);
  }

  // --- Platform admin (role 'admin' only; enforced server-side) ---

  /// Platform-wide overview: user counts, shops, sales totals, recents.
  Future<Map<String, dynamic>> adminOverview(String token) async {
    final response = await _send((client) => client.get(
          _apiUri('/admin/overview'),
          headers: _headers(bearer: token),
        ));
    return _ok(response);
  }

  /// Lists every app user (optionally filtered by role name).
  Future<List<Map<String, dynamic>>> adminListUsers(
      String token, {String? role}) async {
    final response = await _send((client) => client.get(
          _apiUri('/admin/users')
              .replace(queryParameters: role == null ? null : {'role': role}),
          headers: _headers(bearer: token),
        ));
    final list = _ok(response)['users'];
    if (list is List) return list.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  /// Onboards a new user: an owner (gets a fresh shop) or an attendant
  /// (requires [shopId] of an existing owner shop). Admin-only server-side.
  Future<Map<String, dynamic>> adminCreateUser(
    String token, {
    required String name,
    required String email,
    required String password,
    required String role,
    String? shopId,
  }) async {
    final response = await _send((client) => client.post(
          _apiUri('/admin/users'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({
            'name': name,
            'email': email,
            'password': password,
            'role': role,
            if (shopId != null) 'shopId': shopId,
          }),
        ));
    return _ok(response);
  }

  /// Updates a user's display name, role (owner/attendant) and/or
  /// status ('active'/'suspended').
  Future<Map<String, dynamic>> adminUpdateUser(
    String token,
    String userId, {
    String? displayName,
    String? role,
    String? status,
  }) async {
    final response = await _send((client) => client.patch(
          _apiUri('/admin/users/$userId'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({
            if (displayName != null) 'displayName': displayName,
            if (role != null) 'role': role,
            if (status != null) 'status': status,
          }),
        ));
    return _ok(response);
  }

  /// Break-glass: fetches a shop's snapshot data for support purposes.
  /// Requires a reason (min. 10 chars); every access is audit-logged
  /// server-side before the data is returned.
  Future<Map<String, dynamic>> adminAccessShop(
      String token, String shopId, String reason) async {
    final response = await _send((client) => client.post(
          _apiUri('/admin/shop-access'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({'shopId': shopId, 'reason': reason}),
        ));
    return _ok(response);
  }

  /// Removes a user's app profile (revokes app access; the Neon Auth
  /// login itself remains but is blocked with no_profile).
  Future<Map<String, dynamic>> adminDeleteUser(
      String token, String userId) async {
    final response = await _send((client) => client.delete(
          _apiUri('/admin/users/$userId'),
          headers: _headers(bearer: token),
        ));
    return _ok(response);
  }

  /// Pushes a shop snapshot JSON document to Postgres via the Function.
  Future<Map<String, dynamic>> pushSnapshot(
      String token, String shopId, Map<String, dynamic> data) async {
    final response = await _send((client) => client.post(
          _apiUri('/snapshot'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({'shopId': shopId, 'data': data}),
        ));
    return _ok(response);
  }

  /// Pulls the latest snapshot for [shopId], or null when none exists yet.
  Future<Map<String, dynamic>?> pullSnapshot(
      String token, String shopId) async {
    final response = await _send((client) => client.get(
          _apiUri('/snapshot').replace(queryParameters: {'shopId': shopId}),
          headers: _headers(bearer: token),
        ));
    if (response.statusCode == 404) return null;
    final data = _ok(response)['data'];
    return data is Map<String, dynamic> ? data : null;
  }
}
