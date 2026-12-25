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
  const NeonSession({
    required this.userId,
    required this.email,
    this.displayName,
    required this.role,
    required this.shopId,
    this.isDeveloper = false,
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
      );

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'email': email,
        'displayName': displayName,
        'role': role.name,
        'shopId': shopId,
        'isDeveloper': isDeveloper,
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
  void Function(String cookie)? onCookieChanged;

  static const _timeout = Duration(seconds: 20);

  Uri _authUri(String path) => Uri.parse('${NeonConfig.authBaseUrl}$path');
  Uri _apiUri(String path) => Uri.parse('${NeonConfig.apiBaseUrl}$path');

  void _captureCookie(http.Response response) {
    final header = response.headers['set-cookie'];
    if (header == null || header.isEmpty) return;
    final match = RegExp(
      r'(__Secure-neon-auth\.session_token=[^;,]+|[^=;,]*session[^=;,]*=[^;,]+)',
    ).firstMatch(header);
    final next = match?.group(1);
    if (next != null && next.isNotEmpty && next != cookie) {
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
    final response = await _send(
        (client) => client.get(_authUri('/token'), headers: _headers()));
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
            if (useGzip)
              'dataGzip': compressed['payload']
            else
              'data': data,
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
