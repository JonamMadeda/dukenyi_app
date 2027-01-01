import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_installer.dart';
import 'updater_config.dart';

class UpdateInfo {
  final String version;

  /// Build number from a `vX.Y.Z+NN` tag, when the tag carries one.
  final int? buildNumber;
  final String downloadUrl;
  final String assetName;
  final String? notes;
  final String releaseUrl;
  final String? sha256Checksum;
  const UpdateInfo({
    required this.version,
    this.buildNumber,
    required this.downloadUrl,
    required this.assetName,
    this.notes,
    required this.releaseUrl,
    this.sha256Checksum,
  });

  Map<String, dynamic> toJson() => {
        'version': version,
        'buildNumber': buildNumber,
        'downloadUrl': downloadUrl,
        'assetName': assetName,
        'notes': notes,
        'releaseUrl': releaseUrl,
        'sha256Checksum': sha256Checksum,
      };

  static UpdateInfo? fromJson(Map<String, dynamic> json) {
    final version = json['version'] as String?;
    final downloadUrl = json['downloadUrl'] as String?;
    final assetName = json['assetName'] as String?;
    if (version == null || downloadUrl == null || assetName == null) {
      return null;
    }
    return UpdateInfo(
      version: version,
      buildNumber: (json['buildNumber'] as num?)?.toInt(),
      downloadUrl: downloadUrl,
      assetName: assetName,
      notes: json['notes'] as String?,
      releaseUrl: json['releaseUrl'] as String? ?? '',
      sha256Checksum: json['sha256Checksum'] as String?,
    );
  }
}

String formatReleaseNotes(String? notes) {
  var text = (notes ?? '').trim();
  if (text.isEmpty) return '';

  text = text
      .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');

  return text
      .split('\n')
      .map((rawLine) {
        var line = rawLine.trim();
        if (line.isEmpty || RegExp(r'^[-*_]{3,}$').hasMatch(line)) {
          return '';
        }
        line = line.replaceFirst(RegExp(r'^#{1,6}\s+'), '');
        line = line.replaceAllMapped(
          RegExp(r'!\[([^\]]*)\]\([^)]+\)'),
          (match) => match.group(1) ?? '',
        );
        line = line.replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\([^)]+\)'),
          (match) => match.group(1) ?? '',
        );
        line = line.replaceFirst(RegExp(r'^[-*+]\s+'), '• ');
        return line.replaceAll(RegExp(r'[*_`~]'), '');
      })
      .join('\n')
      .trim();
}

/// Outcome of a detailed update check (manual flows show the reason,
/// automatic checks only act on [update]).
class UpdateCheckResult {
  final UpdateInfo? update;
  final String? error;
  const UpdateCheckResult({this.update, this.error});
  bool get checkedOk => error == null;
}

/// A dotted version split into its numeric name parts and its `+build`
/// suffix (0 when the version carries no build number).
class ParsedVersion {
  final List<int> parts;
  final int build;
  const ParsedVersion(this.parts, this.build);
}

ParsedVersion parseVersion(String version) {
  var text = version.trim().replaceFirst(RegExp(r'^v'), '');
  var build = 0;
  final plus = text.indexOf('+');
  if (plus >= 0) {
    build = int.tryParse(text.substring(plus + 1).split('-').first) ?? 0;
    text = text.substring(0, plus);
  }
  // Strip any pre-release suffix (`-beta.1` etc.) from the name part.
  text = text.split('-').first;
  final parts = text.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  return ParsedVersion(parts.isEmpty ? const [0] : parts, build);
}

/// Compares dotted numeric versions (missing parts count as 0). When the
/// names tie, the `+build` number decides, so a hotfix published as the
/// same versionName with a higher build code is still seen as newer —
/// and a `v2.3.15+20` tag never parses its last part as 0.
int compareVersions(String a, String b) {
  final pa = parseVersion(a);
  final pb = parseVersion(b);
  final length =
      pa.parts.length > pb.parts.length ? pa.parts.length : pb.parts.length;
  for (var i = 0; i < length; i++) {
    final av = i < pa.parts.length ? pa.parts[i] : 0;
    final bv = i < pb.parts.length ? pb.parts[i] : 0;
    if (av != bv) return av.compareTo(bv);
  }
  return pa.build.compareTo(pb.build);
}

bool isNewerVersion(String latest, String current) =>
    compareVersions(latest, current) > 0;

/// Newer when the release name beats the installed name, or ties it with
/// a higher build number. A release tag without a build number never
/// beats an installed build of the same name by build alone.
bool isNewerRelease(
  String latestVersion,
  int? latestBuild,
  String currentVersion,
  String currentBuild,
) {
  final cmp = compareVersions(
    latestBuild == null ? latestVersion : '$latestVersion+$latestBuild',
    '$currentVersion+${int.tryParse(currentBuild) ?? 0}',
  );
  return cmp > 0;
}

const _abiMarkers = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];

bool _looksLikeDebugApk(String name) {
  final lower = name.toLowerCase();
  return lower == 'app-debug.apk' || lower.endsWith('-debug.apk');
}

/// Parses a GitHub `releases/latest` payload and selects the best APK:
/// 1. the legacy `app-release.apk` universal asset,
/// 2. any universal APK (no ABI marker in the name),
/// 3. an APK matching [deviceAbi] when given,
/// 4. the first APK asset.
/// Debug APKs are never selected. Returns null when the payload has no
/// usable APK.
UpdateInfo? parseLatestRelease(Map<String, dynamic> json, {String? deviceAbi}) {
  final tag = json['tag_name'] as String?;
  if (tag == null || tag.isEmpty) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  final apkAssets = <Map<String, dynamic>>[];
  for (final asset in assets) {
    if (asset is Map) {
      final map = asset.map((k, v) => MapEntry('$k', v));
      final name = (map['name'] as String? ?? '').trim();
      if (name.toLowerCase().endsWith('.apk') && !_looksLikeDebugApk(name)) {
        apkAssets.add(map);
      }
    }
  }
  if (apkAssets.isEmpty) return null;
  String nameOf(Map<String, dynamic> a) => a['name'] as String? ?? '';
  Map<String, dynamic>? chosen;
  for (final asset in apkAssets) {
    if (nameOf(asset).toLowerCase() == 'app-release.apk') {
      chosen = asset;
      break;
    }
  }
  chosen ??= apkAssets.cast<Map<String, dynamic>?>().firstWhere(
        (a) => a != null && !_abiMarkers.any((m) => nameOf(a).contains(m)),
        orElse: () => null,
      );
  if (chosen == null && deviceAbi != null) {
    for (final asset in apkAssets) {
      if (nameOf(asset).contains(deviceAbi)) {
        chosen = asset;
        break;
      }
    }
  }
  chosen ??= apkAssets.first;
  final url = chosen['browser_download_url'] as String?;
  if (url == null || url.isEmpty) return null;
  final digest = chosen['digest'] as String?;
  final parsed = parseVersion(tag);
  return UpdateInfo(
    version: parsed.parts.join('.'),
    buildNumber: tag.contains('+') ? parsed.build : null,
    downloadUrl: url,
    assetName: nameOf(chosen),
    notes: json['body'] as String?,
    releaseUrl: json['html_url'] as String? ?? '',
    sha256Checksum:
        digest != null && RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)
            ? digest.substring('sha256:'.length)
            : null,
  );
}

/// Total size from a `Content-Range: bytes <start>-<end>/<total>` header,
/// or null when unparseable/`*`.
int? totalFromContentRange(String? header) {
  if (header == null) return null;
  final slash = header.lastIndexOf('/');
  if (slash < 0) return null;
  return int.tryParse(header.substring(slash + 1).trim());
}

/// Checks GitHub Releases for a newer version. All failures are silent
/// (error string / null update) for the startup check so update checks
/// never break the offline app.
///
/// Automatic checks are throttled (persisted across launches) and use
/// ETag caching: unauthenticated GitHub API quota is 60 requests/hour
/// per IP, and checking on every resume used to burn it within minutes
/// on shared mobile carrier NAT addresses — after which updates were
/// silently invisible for the rest of the hour.
class AppUpdater {
  const AppUpdater();

  static const _kLastCheckMs = 'updater_last_check_ms';
  static const _kEtag = 'updater_etag';
  static const _kCachedRelease = 'updater_cached_release';
  static const _kRateLimitedUntilMs = 'updater_rate_limited_until_ms';

  /// How long after a successful automatic check before checking again.
  static const autoCheckInterval = Duration(hours: 6);

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Returns update info when the latest GitHub release is newer than
  /// the installed version, otherwise null.
  Future<UpdateInfo?> checkForUpdate() async {
    final result = await checkDetailed();
    return result.update;
  }

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<UpdateInfo?> _cachedRelease(SharedPreferences? prefs) async {
    final raw = prefs?.getString(_kCachedRelease);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return UpdateInfo.fromJson(decoded);
    } catch (_) {}
    return null;
  }

  Future<UpdateInfo?> _newerCached(SharedPreferences? prefs) async {
    final cached = await _cachedRelease(prefs);
    if (cached == null) return null;
    try {
      final package = await PackageInfo.fromPlatform();
      return isNewerRelease(
        cached.version,
        cached.buildNumber,
        package.version,
        package.buildNumber,
      )
          ? cached
          : null;
    } catch (_) {
      return cached;
    }
  }

  /// Detailed check used by manual flows: distinguishes "up to date"
  /// from "could not check" (network / GitHub rate limit / bad payload).
  /// With [force] (manual "Check for updates") the 6-hour automatic
  /// throttle is bypassed, but a known GitHub rate-limit window is still
  /// respected — retrying inside it only wastes quota; the cached
  /// release (if any) is returned instead. Transient network/5xx
  /// failures retry once after a short delay.
  Future<UpdateCheckResult> checkDetailed({bool force = false}) async {
    if (!UpdaterConfig.isConfigured) {
      return const UpdateCheckResult(error: 'not_configured');
    }
    final prefs = await _prefs();
    final now = DateTime.now();

    final rateLimitedUntil = prefs?.getInt(_kRateLimitedUntilMs);
    if (rateLimitedUntil != null &&
        now.isBefore(DateTime.fromMillisecondsSinceEpoch(rateLimitedUntil))) {
      final cached = await _newerCached(prefs);
      return UpdateCheckResult(
        update: cached,
        error: cached == null ? 'rate_limited' : null,
      );
    }

    if (!force) {
      final lastCheck = prefs?.getInt(_kLastCheckMs);
      if (lastCheck != null &&
          now.difference(DateTime.fromMillisecondsSinceEpoch(lastCheck)) <
              autoCheckInterval) {
        // Throttled: answer from the persisted release, no network.
        return UpdateCheckResult(update: await _newerCached(prefs));
      }
    }

    String? deviceAbi;
    if (isAndroid) {
      try {
        deviceAbi = await AppInstaller.getAbi();
      } catch (_) {
        deviceAbi = null;
      }
    }
    final etag = prefs?.getString(_kEtag);

    for (var attempt = 0; attempt < 2; attempt++) {
      final client = http.Client();
      try {
        final response = await client.get(
          Uri.parse(UpdaterConfig.latestReleaseUrl),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Dukenyi-Updater',
            if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
          },
        ).timeout(const Duration(seconds: 20));

        if (response.statusCode == 304) {
          await prefs?.setInt(
              _kLastCheckMs, DateTime.now().millisecondsSinceEpoch);
          return UpdateCheckResult(update: await _newerCached(prefs));
        }
        if (response.statusCode == 403 || response.statusCode == 429) {
          await _storeRateLimit(prefs, response);
          final cached = await _newerCached(prefs);
          return UpdateCheckResult(
            update: cached,
            error: cached == null ? 'rate_limited' : null,
          );
        }
        if (response.statusCode >= 500 && attempt == 0) {
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        if (response.statusCode != 200) {
          return UpdateCheckResult(error: 'http_${response.statusCode}');
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) {
          return const UpdateCheckResult(error: 'bad_response');
        }
        final info = parseLatestRelease(decoded, deviceAbi: deviceAbi);
        if (info == null) {
          return const UpdateCheckResult(error: 'no_apk_asset');
        }
        await prefs?.setInt(
            _kLastCheckMs, DateTime.now().millisecondsSinceEpoch);
        final newEtag = response.headers['etag'];
        if (newEtag != null) await prefs?.setString(_kEtag, newEtag);
        await prefs?.setString(_kCachedRelease, jsonEncode(info.toJson()));
        final package = await PackageInfo.fromPlatform();
        return UpdateCheckResult(
          update: isNewerRelease(
            info.version,
            info.buildNumber,
            package.version,
            package.buildNumber,
          )
              ? info
              : null,
        );
      } catch (_) {
        if (attempt == 0) {
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        return const UpdateCheckResult(error: 'network');
      } finally {
        client.close();
      }
    }
    return const UpdateCheckResult(error: 'network');
  }

  Future<void> _storeRateLimit(
      SharedPreferences? prefs, http.Response response) async {
    if (prefs == null) return;
    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    final reset = int.tryParse(response.headers['x-ratelimit-reset'] ?? '');
    DateTime until;
    if (retryAfter != null) {
      until = DateTime.now().add(Duration(seconds: retryAfter));
    } else if (reset != null) {
      until = DateTime.fromMillisecondsSinceEpoch(reset * 1000);
    } else {
      until = DateTime.now().add(const Duration(hours: 1));
    }
    await prefs.setInt(_kRateLimitedUntilMs, until.millisecondsSinceEpoch);
    await prefs.setInt(_kLastCheckMs, DateTime.now().millisecondsSinceEpoch);
  }
}
