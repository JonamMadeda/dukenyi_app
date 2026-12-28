import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../data/backup_compression.dart';
import '../models/userrole.dart';
import 'neon_config.dart';
import 'neon_http_client.dart';

class NeonApiException implements Exception {
  final int statusCode;
  final String message;
  const NeonApiException(this.statusCode, this.message);

  /// No usable server response (transport error / timeout, status 0) or a
  /// gateway-style failure while Neon wakes from a cold start. Retrying
  /// the same credentials in place is safe and usually succeeds; the
  /// caller should say so instead of blaming the password.
  bool get isTransient => statusCode == 0 || statusCode >= 500;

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
  final bool isDeveloper;

  /// True when the account was created with a temporary password shared
  /// out-of-band; the user must set their own password before entering
  /// the app (enforced in AuthScreen / ShopBootstrap and server-side by
  /// the flag on app_users).
  final bool mustChangePassword;
  const NeonSession({
    required this.userId,
    required this.email,
    this.displayName,
    required this.role,
    required this.shopId,
    this.isDeveloper = false,
    this.mustChangePassword = false,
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
        isDeveloper: profile['isDeveloper'] == true,
        mustChangePassword: profile['mustChangePassword'] == true,
      );

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'email': email,
        'displayName': displayName,
        'role': role.name,
        'shopId': shopId,
        'isDeveloper': isDeveloper,
        'mustChangePassword': mustChangePassword,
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

  http.Client _client;
  String? cookie;
  void Function(String cookie)? onCookieChanged;

  static const _timeout = Duration(seconds: 20);

  Uri _authUri(String path) => Uri.parse('${NeonConfig.authBaseUrl}$path');
  Uri _apiUri(String path) => Uri.parse('${NeonConfig.apiBaseUrl}$path');

  /// Drops the pooled HTTP client. After a socket/timeout failure the
  /// pool can hand the *next* request a dead connection, which made a
  /// failed sign-in poison the following attempts until an app restart;
  /// a fresh client starts with no pooled connections.
  void _resetClient() {
    try {
      _client.close();
    } catch (_) {}
    _client = createHttpClient(credentialed: true);
  }

  /// Captures the session cookie from a successful response only.
  ///
  /// Multiple Set-Cookie headers arrive comma-joined (attributes such
  /// as Expires also contain commas, so pairs are matched as
  /// `name=value` segments instead of splitting blindly). The
  /// `session_token` pair wins; an empty token value is a deletion
  /// (sign-out) and clears the stored cookie. Error responses never
  /// capture: a failed sign-in must not leave a stale or half-set
  /// cookie behind for the next attempt.
  void _captureCookie(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) return;
    final header = response.headers['set-cookie'];
    if (header == null || header.isEmpty) return;
    String? tokenPair;
    String? fallback;
    for (final match in RegExp(r'([^=;,]+)=([^;,]*)').allMatches(header)) {
      final name = match.group(1)!.trim();
      final value = match.group(2)!;
      if (name.contains('session_token')) {
        tokenPair = value.isEmpty ? '' : '$name=$value';
      } else if (name.contains('session') && value.isNotEmpty) {
        fallback ??= '$name=$value';
      }
    }
    final next = tokenPair ?? fallback;
    if (next == null) return;
    if (next.isEmpty) {
      cookie = null;
      return;
    }
    if (next != cookie) {
      cookie = next;
      onCookieChanged?.call(next);
    }
  }

  Map<String, String> _headers({bool json = false, String? bearer}) {
    return {
      if (json) 'Content-Type': 'application/json',
      if (bearer != null) 'Authorization': 'Bearer $bearer',
      if (!kIsWeb && cookie != null) 'Cookie': cookie!,
    };
  }

  /// Sends one request, optionally retrying transient failures.
  ///
  /// Neon computes cold-start (any 502/503/504, or a connect that times
  /// out while the instance wakes). Sign-in/token/profile GETs pass
  /// [retryTransient] so a cold start resolves inside the same attempt
  /// instead of surfacing as "cannot reach Neon" and needing a restart.
  /// Writes keep the default no-retry (their callers already have
  /// retry paths, and the sync service treats failures as retryable).
  Future<http.Response> _send(
    Future<http.Response> Function(http.Client) send, {
    bool retryTransient = false,
  }) async {
    final attempts = retryTransient ? 3 : 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      try {
        final response = await send(_client).timeout(_timeout);
        _captureCookie(response);
        final gatewayWake = response.statusCode == 502 ||
            response.statusCode == 503 ||
            response.statusCode == 504;
        if (!gatewayWake || attempt == attempts - 1) return response;
      } catch (e) {
        if (attempt == attempts - 1) rethrow;
        _resetClient();
      }
      await Future<void>.delayed(
          Duration(milliseconds: attempt == 0 ? 600 : 1500));
    }
    throw StateError('unreachable');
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
      final response = await _send(
        (client) => client.get(_apiUri('/health')),
        retryTransient: true,
      );
      return response.statusCode == 200 && _decode(response)['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Signs in with email/password and captures the session cookie.
  /// Returns the decoded `{token, user}` body.
  ///
  /// Any cookie from a previous identity is dropped *before* the
  /// request and again on failure: presenting the previous user's
  /// (attendant's) session cookie on a new sign-in, or keeping a
  /// cookie captured from a failed attempt, made the next correct
  /// attempt mint a token for the wrong/stale session (or none) until
  /// the app was restarted and the in-memory cookie was gone.
  Future<Map<String, dynamic>> signIn(String email, String password) async {
    cookie = null;
    try {
      final response = await _send(
        (client) => client.post(
          _authUri('/sign-in/email'),
          headers: _headers(json: true),
          body: jsonEncode({'email': email, 'password': password}),
        ),
        retryTransient: true,
      );
      return _ok(response);
    } catch (_) {
      cookie = null;
      rethrow;
    }
  }

  /// Ends the current Neon Auth session (best effort) and drops the cookie.
  Future<void> signOut() async {
    try {
      await _send(
        (client) => client.post(
          _authUri('/sign-out'),
          headers: _headers(json: true),
          body: '{}',
        ),
        retryTransient: true,
      );
    } catch (_) {
      // Local sign-out proceeds regardless of network state.
    } finally {
      // Always drop the in-memory cookie (and reset the pooled client,
      // whose connection may be the reason sign-out failed) so the next
      // identity starts from a clean slate without an app restart.
      cookie = null;
      _resetClient();
    }
  }

  /// Mints a short-lived JWT for the signed-in session (`GET /token`).
  Future<String> fetchToken() async {
    final response = await _send(
      (client) => client.get(_authUri('/token'), headers: _headers()),
      retryTransient: true,
    );
    final token = _ok(response)['token'];
    if (token is String && token.isNotEmpty) return token;
    throw const NeonApiException(0, 'token missing from response');
  }

  // There is deliberately no owner self-registration client: owner
  // accounts are created by the platform admin only (see
  // [adminCreateUser]); the server rejects unauthenticated/non-admin
  // attempts. Attendant accounts are created by their shop owner (see
  // [createAttendant]).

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
    final response = await _send(
      (client) => client.get(
        _apiUri('/profile'),
        headers: _headers(bearer: token),
      ),
      // The Function + Postgres cold-start path: retrying here keeps a
      // waking database from surfacing as a failed sign-in.
      retryTransient: true,
    );
    return _ok(response);
  }

  /// Changes the signed-in user's own password. The server verifies
  /// [currentPassword] against Neon Auth (profile email, rate-limited)
  /// before applying [newPassword] via the auth service account, and
  /// clears the must-change flag for temporary-password accounts.
  Future<void> changePassword(
      String token, String currentPassword, String newPassword) async {
    final response = await _send((client) => client.post(
          _apiUri('/profile/change-password'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({
            'currentPassword': currentPassword,
            'newPassword': newPassword,
          }),
        ));
    _ok(response);
  }

  /// Updates an attendant in the signed-in owner's shop: display name,
  /// login email, password (blank/null keeps the current one) and
  /// status ('active'/'suspended'). Requires an owner JWT (enforced
  /// server-side); email/password changes are applied by Neon Auth
  /// server-side -- the password is never stored by the Function.
  Future<Map<String, dynamic>> updateAttendant(
    String token,
    String userId, {
    String? displayName,
    String? email,
    String? password,
    String? status,
  }) async {
    final response = await _send((client) => client.patch(
          _apiUri('/attendants/$userId'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({
            if (displayName != null) 'displayName': displayName,
            if (email != null) 'email': email,
            if (password != null && password.isNotEmpty) 'password': password,
            if (status != null) 'status': status,
          }),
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

  /// Backup-health metadata per shop (last cloud snapshot/version/event
  /// activity). Contains no shop record contents.
  Future<List<Map<String, dynamic>>> adminSyncHealth(String token) async {
    final response = await _send((client) => client.get(
          _apiUri('/admin/sync-health'),
          headers: _headers(bearer: token),
        ));
    final list = _ok(response)['shops'];
    if (list is List) return list.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  /// Lists recent security-audit entries (newest first): account
  /// creations, password changes, suspensions, removals, attendant
  /// edits. Admin-only server-side; metadata never contains secrets.
  Future<List<Map<String, dynamic>>> adminAuditLog(String token,
      {int limit = 100}) async {
    final response = await _send((client) => client.get(
          _apiUri('/admin/audit-log')
              .replace(queryParameters: {'limit': '$limit'}),
          headers: _headers(bearer: token),
        ));
    final list = _ok(response)['entries'];
    if (list is List) return list.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  /// Lists every app user (optionally filtered by role name).
  Future<List<Map<String, dynamic>>> adminListUsers(String token,
      {String? role}) async {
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

  /// Removes a user's app profile and, best effort server-side, their
  /// Neon Auth login too (revokes app access either way).
  Future<Map<String, dynamic>> adminDeleteUser(
      String token, String userId) async {
    final response = await _send((client) => client.delete(
          _apiUri('/admin/users/$userId'),
          headers: _headers(bearer: token),
        ));
    return _ok(response);
  }

  /// Pushes a shop snapshot as a new immutable cloud version. The server
  /// verifies [dataHash] (SHA-256 of the canonical snapshot JSON), keeps
  /// the previous versions, and — unless this is an owner [replace] of the
  /// whole shop — rejects pushes based on a stale merge generation.
  Future<Map<String, dynamic>> pushSnapshot(
      String token, String shopId, Map<String, dynamic> data,
      {String? versionId,
      String? dataHash,
      String? deviceId,
      int? generation,
      bool replace = false}) async {
    final compressed = compressJsonMap(data);
    final useGzip = compressed['encoding'] == 'gzip' &&
        (compressed['payload'] as String).length >= 1024;
    final response = await _send((client) => client.post(
          _apiUri('/snapshot'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({
            'shopId': shopId,
            if (useGzip) 'dataGzip': compressed['payload'] else 'data': data,
            if (versionId != null) 'versionId': versionId,
            if (dataHash != null) 'dataHash': dataHash,
            if (deviceId != null) 'deviceId': deviceId,
            if (generation != null) 'generation': generation,
            if (replace) 'replace': true,
          }),
        ));
    return _ok(response);
  }

  /// Pulls the latest snapshot (or one specific [versionId]) for [shopId]
  /// together with its version metadata, or null when none exists yet.
  Future<NeonSnapshotPull?> pullSnapshotRecord(String token, String shopId,
      {String? versionId}) async {
    final response = await _send((client) => client.get(
          _apiUri('/snapshot').replace(queryParameters: {
            'shopId': shopId,
            if (versionId != null) 'versionId': versionId,
          }),
          headers: _headers(bearer: token),
        ));
    if (response.statusCode == 404) return null;
    final decoded = _ok(response);
    final data = decoded['data'];
    if (data is! Map<String, dynamic>) return null;
    return NeonSnapshotPull(
      data: data,
      versionId: decoded['versionId'] as String?,
      hash: decoded['dataHash'] as String?,
      generation: (decoded['generation'] as num?)?.toInt(),
      eventSeq: (decoded['eventSeq'] as num?)?.toInt(),
      updatedAt: DateTime.tryParse('${decoded['updatedAt'] ?? ''}'),
    );
  }

  /// Fetches only the latest version metadata for [shopId] (hash and
  /// generation, without downloading the snapshot data), or null when no
  /// cloud snapshot exists yet. Lets sync skip the download when this
  /// device is already up to date.
  Future<NeonSnapshotPull?> pullSnapshotMeta(
      String token, String shopId) async {
    final response = await _send((client) => client.get(
          _apiUri('/snapshot')
              .replace(queryParameters: {'shopId': shopId, 'meta': '1'}),
          headers: _headers(bearer: token),
        ));
    if (response.statusCode == 404) return null;
    final decoded = _ok(response);
    return NeonSnapshotPull(
      data: const {},
      versionId: decoded['versionId'] as String?,
      hash: decoded['dataHash'] as String?,
      generation: (decoded['generation'] as num?)?.toInt(),
      eventSeq: (decoded['eventSeq'] as num?)?.toInt(),
      updatedAt: DateTime.tryParse('${decoded['updatedAt'] ?? ''}'),
    );
  }

  /// Pulls the latest snapshot for [shopId], or null when none exists yet.
  Future<Map<String, dynamic>?> pullSnapshot(
          String token, String shopId) async =>
      (await pullSnapshotRecord(token, shopId))?.data;

  /// Lists recent cloud versions for [shopId] (metadata only, no data),
  /// newest first — used by the restore-from-cloud picker.
  Future<List<NeonSnapshotVersion>> listSnapshotVersions(
      String token, String shopId,
      {int limit = 50}) async {
    final response = await _send((client) => client.get(
          _apiUri('/snapshot/versions').replace(queryParameters: {
            'shopId': shopId,
            'limit': '$limit',
          }),
          headers: _headers(bearer: token),
        ));
    final list = _ok(response)['versions'];
    if (list is! List) return const [];
    return [
      for (final row in list.whereType<Map<String, dynamic>>())
        NeonSnapshotVersion(
          id: row['id'] as String,
          hash: row['dataHash'] as String?,
          generation: (row['generation'] as num?)?.toInt(),
          sizeBytes: (row['sizeBytes'] as num?)?.toInt(),
          createdAt: DateTime.tryParse('${row['createdAt'] ?? ''}'),
          counts: {
            for (final e in ((row['recordCounts'] as Map?) ?? {}).entries)
              e.key.toString(): (e.value as num?)?.toInt() ?? 0,
          },
        ),
    ];
  }

  /// Pushes a batch of journal events (idempotent by eventId server-side).
  /// Returns how many were newly accepted vs already known, plus the
  /// shop's latest event sequence / generation.
  Future<NeonEventPushResult> pushEvents(
    String token,
    String shopId,
    List<Map<String, dynamic>> events,
  ) async {
    final response = await _send((client) => client.post(
          _apiUri('/events'),
          headers: _headers(json: true, bearer: token),
          body: jsonEncode({'shopId': shopId, 'events': events}),
        ));
    final decoded = _ok(response);
    return NeonEventPushResult(
      accepted: (decoded['accepted'] as num?)?.toInt() ?? 0,
      duplicates: (decoded['duplicates'] as num?)?.toInt() ?? 0,
      latestSeq: (decoded['latestSeq'] as num?)?.toInt() ?? 0,
      generation: (decoded['generation'] as num?)?.toInt() ?? 1,
    );
  }

  /// Pulls events after [afterSeq] for the shop’s current generation,
  /// oldest first. [latestSeq] is the highest sequence in this generation
  /// (advances the caller’s cursor even across sequence gaps).
  Future<NeonEventPage> pullEvents(
    String token,
    String shopId, {
    required int afterSeq,
    int limit = 200,
  }) async {
    final response = await _send((client) => client.get(
          _apiUri('/events').replace(queryParameters: {
            'shopId': shopId,
            'afterSeq': '$afterSeq',
            'limit': '$limit',
          }),
          headers: _headers(bearer: token),
        ));
    final decoded = _ok(response);
    final list = decoded['events'];
    return NeonEventPage(
      events: [
        if (list is List)
          for (final row in list.whereType<Map<String, dynamic>>())
            NeonEventRecord(
              seq: (row['seq'] as num?)?.toInt() ??
                  int.parse('${row['seq'] ?? 0}'),
              data: row,
            ),
      ],
      latestSeq: (decoded['latestSeq'] as num?)?.toInt() ??
          int.tryParse('${decoded['latestSeq'] ?? 0}') ??
          0,
      oldestSeq: (decoded['oldestSeq'] as num?)?.toInt() ??
          int.tryParse('${decoded['oldestSeq'] ?? 0}') ??
          0,
      generation: (decoded['generation'] as num?)?.toInt() ?? 1,
    );
  }
}

/// One replicated event as pulled from the cloud (raw row; the sync
/// service converts it to a ShopEvent and skips unknown future types).
class NeonEventRecord {
  final int seq;
  final Map<String, dynamic> data;
  const NeonEventRecord({required this.seq, required this.data});
}

class NeonEventPage {
  final List<NeonEventRecord> events;
  final int latestSeq;

  /// Oldest event sequence still available server-side (latestSeq + 1
  /// when none remain). A cursor below this means pruned history was
  /// skipped and the device must re-bootstrap from a snapshot.
  final int oldestSeq;
  final int generation;
  const NeonEventPage({
    required this.events,
    required this.latestSeq,
    this.oldestSeq = 0,
    required this.generation,
  });
}

class NeonEventPushResult {
  final int accepted;
  final int duplicates;
  final int latestSeq;
  final int generation;
  const NeonEventPushResult({
    required this.accepted,
    required this.duplicates,
    required this.latestSeq,
    required this.generation,
  });
}

/// A pulled cloud snapshot plus its version metadata.
class NeonSnapshotPull {
  final Map<String, dynamic> data;
  final String? versionId;
  final String? hash;
  final int? generation;

  /// Highest event sequence already reflected in this snapshot (0 when
  /// the snapshot predates event sync). Devices baseline their event
  /// cursor here after adopting a snapshot.
  final int? eventSeq;
  final DateTime? updatedAt;
  const NeonSnapshotPull({
    required this.data,
    this.versionId,
    this.hash,
    this.generation,
    this.eventSeq,
    this.updatedAt,
  });
}

/// Metadata for one immutable cloud snapshot version.
class NeonSnapshotVersion {
  final String id;
  final String? hash;
  final int? generation;
  final int? sizeBytes;
  final DateTime? createdAt;
  final Map<String, int> counts;
  const NeonSnapshotVersion({
    required this.id,
    this.hash,
    this.generation,
    this.sizeBytes,
    this.createdAt,
    this.counts = const {},
  });
  int get sales => counts['sales'] ?? 0;
  int get products => counts['products'] ?? 0;
}
