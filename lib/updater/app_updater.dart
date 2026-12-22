import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'updater_config.dart';

class UpdateInfo {
  final String version;
  final String downloadUrl;
  final String assetName;
  final String? notes;
  final String releaseUrl;
  final String? sha256Checksum;
  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.assetName,
    this.notes,
    required this.releaseUrl,
    this.sha256Checksum,
  });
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

List<int> _versionParts(String version) => version
    .trim()
    .replaceFirst(RegExp(r'^v'), '')
    .split('-')
    .first
    .split('.')
    .map((part) => int.tryParse(part) ?? 0)
    .toList();

/// Compares dotted numeric versions (missing parts count as 0).
int compareVersions(String a, String b) {
  final pa = _versionParts(a);
  final pb = _versionParts(b);
  final length = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < length; i++) {
    final av = i < pa.length ? pa[i] : 0;
    final bv = i < pb.length ? pb[i] : 0;
    if (av != bv) return av.compareTo(bv);
  }
  return 0;
}

bool isNewerVersion(String latest, String current) =>
    compareVersions(latest, current) > 0;

const _abiMarkers = ['arm64-v8a', 'armeabi-v7a', 'x86_64'];

/// Parses a GitHub `releases/latest` payload and selects the best APK:
/// 1. the legacy `app-release.apk` universal asset,
/// 2. any universal APK (no ABI marker in the name),
/// 3. an APK matching [deviceAbi] when given,
/// 4. the first APK asset.
/// Returns null when the payload has no usable APK.
UpdateInfo? parseLatestRelease(Map<String, dynamic> json, {String? deviceAbi}) {
  final tag = json['tag_name'] as String?;
  if (tag == null || tag.isEmpty) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  final apkAssets = <Map<String, dynamic>>[];
  for (final asset in assets) {
    if (asset is Map<String, dynamic> &&
        (asset['name'] as String? ?? '').endsWith('.apk')) {
      apkAssets.add(asset);
    }
  }
  if (apkAssets.isEmpty) return null;
  String nameOf(Map<String, dynamic> a) => a['name'] as String? ?? '';
  Map<String, dynamic>? chosen;
  for (final asset in apkAssets) {
    if (nameOf(asset) == 'app-release.apk') {
      chosen = asset;
      break;
    }
  }
  chosen ??= apkAssets.cast<Map<String, dynamic>?>().firstWhere(
        (a) => !_abiMarkers.any((m) => nameOf(a!).contains(m)),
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
  return UpdateInfo(
    version: tag.replaceFirst(RegExp(r'^v'), ''),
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

/// Checks GitHub Releases for a newer version and installs it in place
/// (Android APK install-over; same signing key required -- see
/// android/key.properties setup). All failures are silent (null)
/// for the startup check so update checks never break the offline app.
class AppUpdater {
  const AppUpdater();

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Returns update info when the latest GitHub release is newer than
  /// the installed version, otherwise null.
  Future<UpdateInfo?> checkForUpdate() async {
    final result = await checkDetailed();
    return result.update;
  }

  /// Detailed check used by manual flows: distinguishes "up to date"
  /// from "could not check" (network / GitHub rate limit / bad payload).
  /// Retries once after a short delay on transient failures.
  Future<UpdateCheckResult> checkDetailed() async {
    if (!UpdaterConfig.isConfigured) {
      return const UpdateCheckResult(error: 'not_configured');
    }
    String? deviceAbi;
    if (isAndroid) {
      try {
        deviceAbi = await OtaUpdate().getAbi();
      } catch (_) {
        deviceAbi = null;
      }
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = http.Client();
      try {
        final response = await client.get(
          Uri.parse(UpdaterConfig.latestReleaseUrl),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Dukenyi-Updater',
          },
        ).timeout(const Duration(seconds: 20));
        if (response.statusCode == 403 || response.statusCode == 429) {
          if (attempt == 0) {
            await Future.delayed(const Duration(seconds: 2));
            continue;
          }
          return const UpdateCheckResult(error: 'rate_limited');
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
        final package = await PackageInfo.fromPlatform();
        return UpdateCheckResult(
          update: isNewerVersion(info.version, package.version) ? info : null,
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

  /// Downloads the release APK and opens the Android installer.
  /// Emits [OtaEvent]s: downloading (value = percent), installing,
  /// or an error status with a message in `value`.
  Stream<OtaEvent> downloadAndInstall(UpdateInfo info) {
    return OtaUpdate().execute(
      info.downloadUrl,
      headers: const {
        'Accept': 'application/vnd.android.package-archive',
        'User-Agent': 'Dukenyi-Updater',
      },
      destinationFilename: info.assetName,
      sha256checksum: info.sha256Checksum,
    );
  }
}
