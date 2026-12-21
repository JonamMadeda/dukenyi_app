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
  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.assetName,
    this.notes,
    required this.releaseUrl,
  });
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

/// Parses a GitHub `releases/latest` payload, preferring the
/// `app-release.apk` asset (falling back to the first `.apk` asset).
/// Returns null when the payload has no usable APK.
UpdateInfo? parseLatestRelease(Map<String, dynamic> json) {
  final tag = json['tag_name'] as String?;
  if (tag == null || tag.isEmpty) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  Map<String, dynamic>? chosen;
  for (final asset in assets) {
    if (asset is! Map<String, dynamic>) continue;
    final name = asset['name'] as String? ?? '';
    if (name == 'app-release.apk') {
      chosen = asset;
      break;
    }
    chosen ??= name.endsWith('.apk') ? asset : null;
  }
  final url = chosen?['browser_download_url'] as String?;
  if (chosen == null || url == null || url.isEmpty) return null;
  return UpdateInfo(
    version: tag.replaceFirst(RegExp(r'^v'), ''),
    downloadUrl: url,
    assetName: chosen['name'] as String? ?? 'app-release.apk',
    notes: json['body'] as String?,
    releaseUrl: json['html_url'] as String? ?? '',
  );
}

/// Checks GitHub Releases for a newer version and installs it in place
/// (Android APK install-over; same signing key required -- see
/// android/key.properties setup). All failures are silent (null/false)
/// so update checks never break the offline-first app.
class AppUpdater {
  const AppUpdater();

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Returns update info when the latest GitHub release is newer than
  /// the installed version, otherwise null.
  Future<UpdateInfo?> checkForUpdate() async {
    if (!UpdaterConfig.isConfigured) return null;
    final client = http.Client();
    try {
      final response = await client
          .get(
            Uri.parse(UpdaterConfig.latestReleaseUrl),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final info = parseLatestRelease(decoded);
      if (info == null) return null;
      final package = await PackageInfo.fromPlatform();
      return isNewerVersion(info.version, package.version) ? info : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Downloads the release APK and opens the Android installer.
  /// Emits [OtaEvent]s: downloading (value = percent), installing,
  /// or an error status with a message in `value`.
  Stream<OtaEvent> downloadAndInstall(UpdateInfo info) {
    return OtaUpdate().execute(
      info.downloadUrl,
      destinationFilename: info.assetName,
    );
  }
}
