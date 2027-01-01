import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../background/background_service.dart';
import 'app_installer.dart';
import 'app_updater.dart';

enum UpdateDownloadStatus { idle, downloading, downloaded, error, cancelled }

class UpdateDownloadState {
  final UpdateDownloadStatus status;
  final UpdateInfo? info;
  final double? progress;
  final int bytesReceived;
  final int? totalBytes;
  final String? error;
  final String? filePath;

  const UpdateDownloadState({
    required this.status,
    this.info,
    this.progress,
    this.bytesReceived = 0,
    this.totalBytes,
    this.error,
    this.filePath,
  });

  bool get isDownloading => status == UpdateDownloadStatus.downloading;
  bool get isDownloaded => status == UpdateDownloadStatus.downloaded;
  String? get version => info?.version;
}

/// Owns update APK downloads independently of any widget.
///
/// This replaces the `ota_update` plugin for downloading, whose Dart
/// stream is cached in a static field and never reset: after the first
/// download finishes or fails, every later `execute()` returned the same
/// closed stream and no download ever started again (Retry was dead).
/// It also resumes interrupted downloads with HTTP Range requests and
/// persists a completed download, so locking the phone, switching apps,
/// or the process being killed mid-download never loses the update: on
/// the next launch the user is offered the install instead of a fresh
/// 77 MB download. The download itself is kept alive with the
/// foreground service (`BackgroundService`), not with a dialog.
class UpdateDownloader {
  UpdateDownloader._();

  static final UpdateDownloader instance = UpdateDownloader._();

  static const _kPending = 'updater_pending_download';

  final _controller = StreamController<UpdateDownloadState>.broadcast();
  UpdateDownloadState _state =
      const UpdateDownloadState(status: UpdateDownloadStatus.idle);

  UpdateDownloadState get state => _state;

  /// Stable broadcast stream for the lifetime of the process; widgets
  /// subscribe/unsubscribe freely without affecting the download.
  Stream<UpdateDownloadState> get stream => _controller.stream;

  http.Client? _client;
  Future<UpdateDownloadState>? _running;
  bool _foregroundHeld = false;
  bool _pendingRestored = false;

  void _emit(UpdateDownloadState next) {
    _state = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  Future<Directory> _downloadDir() async {
    // Application support on Android is context.filesDir, which the
    // FileProvider `filepaths.xml` exposes as `ota_update/`.
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/ota_update');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _safeName(String assetName) =>
      assetName.replaceAll(RegExp(r'[/\\]'), '_');

  /// Restores a previously completed download (persisted across process
  /// death) so the user can install it without re-downloading. No-op
  /// when nothing is pending, the file is gone, or the pending release
  /// is no longer newer than the installed app (it was installed).
  Future<UpdateDownloadState> restorePendingIfAny() async {
    if (_pendingRestored) return _state;
    _pendingRestored = true;
    if (_state.isDownloading || _state.isDownloaded) return _state;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPending);
      if (raw == null) return _state;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await prefs.remove(_kPending);
        return _state;
      }
      final info = UpdateInfo.fromJson(decoded);
      final path = decoded['path'] as String?;
      if (info == null || path == null) {
        await prefs.remove(_kPending);
        return _state;
      }
      final file = File(path);
      if (!await file.exists() || await file.length() == 0) {
        await prefs.remove(_kPending);
        return _state;
      }
      final package = await PackageInfo.fromPlatform();
      if (!isNewerRelease(info.version, info.buildNumber, package.version,
          package.buildNumber)) {
        await prefs.remove(_kPending);
        return _state;
      }
      if (info.sha256Checksum != null &&
          await _sha256Of(file) != info.sha256Checksum!.toLowerCase()) {
        await prefs.remove(_kPending);
        return _state;
      }
      _emit(UpdateDownloadState(
        status: UpdateDownloadStatus.downloaded,
        info: info,
        progress: 1,
        bytesReceived: await file.length(),
        filePath: path,
      ));
    } catch (_) {
      // A corrupt pending record must never break startup.
    }
    return _state;
  }

  /// Starts (or attaches to) the download of [info]'s APK. Safe to call
  /// repeatedly: while a download runs, later calls return the same
  /// in-flight future; after an error/cancel the call resumes from the
  /// partial file instead of starting over.
  Future<UpdateDownloadState> start(UpdateInfo info) {
    if (_state.isDownloading && _state.info?.downloadUrl == info.downloadUrl) {
      return _running ?? Future.value(_state);
    }
    if (_state.isDownloaded && _state.info?.downloadUrl == info.downloadUrl) {
      return Future.value(_state);
    }
    return _running = _run(info).whenComplete(() => _running = null);
  }

  Future<UpdateDownloadState> _run(UpdateInfo info) async {
    await BackgroundService.requestNotificationPermission();
    await _holdForeground('Downloading update…');
    final client = http.Client();
    _client = client;
    var restartedAfter416 = false;
    try {
      final dir = await _downloadDir();
      final safeName = _safeName(info.assetName);
      final finalFile = File('${dir.path}/$safeName');
      final partFile = File('${dir.path}/$safeName.part');

      if (await finalFile.exists() && await finalFile.length() > 0) {
        final ok = info.sha256Checksum == null ||
            await _sha256Of(finalFile) == info.sha256Checksum!.toLowerCase();
        if (ok) {
          await _persistPending(info, finalFile.path);
          _emit(UpdateDownloadState(
            status: UpdateDownloadStatus.downloaded,
            info: info,
            progress: 1,
            bytesReceived: await finalFile.length(),
            filePath: finalFile.path,
          ));
          await _finishDownloaded(info);
          return _state;
        }
        await finalFile.delete();
      }

      var resumeFrom = await partFile.exists() ? await partFile.length() : 0;
      while (true) {
        _emit(UpdateDownloadState(
          status: UpdateDownloadStatus.downloading,
          info: info,
          bytesReceived: resumeFrom,
        ));
        final request = http.Request('GET', Uri.parse(info.downloadUrl));
        request.headers.addAll(const {
          'Accept': 'application/vnd.android.package-archive',
          'User-Agent': 'Dukenyi-Updater',
        });
        if (resumeFrom > 0) request.headers['Range'] = 'bytes=$resumeFrom-';
        final response =
            await client.send(request).timeout(const Duration(minutes: 2));

        if (response.statusCode == 416 &&
            resumeFrom > 0 &&
            !restartedAfter416) {
          // Server says our partial file is already complete/invalid:
          // drop it and start clean once.
          restartedAfter416 = true;
          await response.stream.drain<void>();
          if (await partFile.exists()) await partFile.delete();
          resumeFrom = 0;
          continue;
        }
        if (response.statusCode != 200 && response.statusCode != 206) {
          await response.stream.drain<void>();
          throw UpdateDownloadException(
              'http_${response.statusCode}', resumeFrom);
        }

        final appending = response.statusCode == 206 && resumeFrom > 0;
        if (!appending) resumeFrom = 0;
        final contentLength = response.contentLength;
        final total = appending
            ? (totalFromContentRange(response.headers['content-range']) ??
                ((contentLength == null || contentLength < 0)
                    ? null
                    : resumeFrom + contentLength))
            : ((contentLength == null || contentLength < 0)
                ? null
                : contentLength);

        final sink = partFile.openWrite(
            mode: appending ? FileMode.append : FileMode.write);
        var received = resumeFrom;
        var lastPercent = -1;
        var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
        try {
          await for (final chunk
              in response.stream.timeout(const Duration(seconds: 90))) {
            sink.add(chunk);
            received += chunk.length;
            final percent =
                total != null && total > 0 ? (received * 100) ~/ total : null;
            final now = DateTime.now();
            if (percent != null &&
                (percent != lastPercent ||
                    now.difference(lastNotify) >
                        const Duration(milliseconds: 400))) {
              lastPercent = percent;
              lastNotify = now;
              _emit(UpdateDownloadState(
                status: UpdateDownloadStatus.downloading,
                info: info,
                progress: total == null ? null : received / total,
                bytesReceived: received,
                totalBytes: total,
              ));
              unawaited(BackgroundService.update(
                  'Downloading update… $percent%',
                  progress: percent));
            }
          }
        } finally {
          await sink.flush();
          await sink.close();
        }

        if (total != null && received < total) {
          throw UpdateDownloadException('incomplete', received);
        }

        if (info.sha256Checksum != null) {
          final actual = await _sha256Of(partFile);
          if (actual != info.sha256Checksum!.toLowerCase()) {
            if (await partFile.exists()) await partFile.delete();
            throw UpdateDownloadException('checksum', received);
          }
        }

        if (await finalFile.exists()) await finalFile.delete();
        await partFile.rename(finalFile.path);
        await _persistPending(info, finalFile.path);
        _emit(UpdateDownloadState(
          status: UpdateDownloadStatus.downloaded,
          info: info,
          progress: 1,
          bytesReceived: received,
          totalBytes: total,
          filePath: finalFile.path,
        ));
        await _finishDownloaded(info);
        return _state;
      }
    } on UpdateDownloadException catch (e) {
      _emit(UpdateDownloadState(
        status: UpdateDownloadStatus.error,
        info: info,
        bytesReceived: e.bytesReceived,
        error: e.code,
      ));
      return _state;
    } catch (e) {
      if (_state.status == UpdateDownloadStatus.downloading) {
        // Cancelled (client closed) or a genuine failure: the .part
        // file is kept, so Retry resumes where it stopped.
        final cancelled = _client == null || !identical(_client, client);
        _emit(UpdateDownloadState(
          status: cancelled
              ? UpdateDownloadStatus.cancelled
              : UpdateDownloadStatus.error,
          info: info,
          bytesReceived: _state.bytesReceived,
          error: cancelled ? null : 'network',
        ));
      }
      return _state;
    } finally {
      _client = null;
      client.close();
      await _releaseForeground();
    }
  }

  Future<void> _finishDownloaded(UpdateInfo info) async {
    await _releaseForeground();
    // Screen may be off / another app in front: a high-importance
    // notification is the only reliable way back in (background
    // activity starts are blocked on Android 10+).
    await AppInstaller.showUpdateReadyNotification(info.version);
  }

  Future<void> _holdForeground(String text) async {
    if (_foregroundHeld) return;
    _foregroundHeld = true;
    await BackgroundService.start(text);
  }

  Future<void> _releaseForeground() async {
    if (!_foregroundHeld) return;
    _foregroundHeld = false;
    await BackgroundService.stop();
  }

  /// Cancels the in-flight download. The partial file is kept so a
  /// later [start] resumes instead of restarting from zero.
  Future<void> cancel() async {
    final client = _client;
    _client = null;
    client?.close();
    if (_state.info != null &&
        _state.status == UpdateDownloadStatus.downloading) {
      _emit(UpdateDownloadState(
        status: UpdateDownloadStatus.cancelled,
        info: _state.info,
        bytesReceived: _state.bytesReceived,
        totalBytes: _state.totalBytes,
      ));
    }
    await _releaseForeground();
  }

  /// Forgets a completed download (deleted/corrupt/mismatched file) so
  /// the next prompt re-downloads cleanly.
  Future<void> discardDownloaded() async {
    final path = _state.filePath;
    _emit(UpdateDownloadState(
      status: UpdateDownloadStatus.idle,
      info: _state.info,
    ));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kPending);
    } catch (_) {}
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    await AppInstaller.cancelUpdateReadyNotification();
  }

  Future<void> _persistPending(UpdateInfo info, String path) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kPending,
        jsonEncode({...info.toJson(), 'path': path}),
      );
    } catch (_) {}
  }

  static Future<String> _sha256Of(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}

class UpdateDownloadException implements Exception {
  final String code;
  final int bytesReceived;
  const UpdateDownloadException(this.code, this.bytesReceived);
  @override
  String toString() => 'UpdateDownloadException($code)';
}

/// Error copy for a failed download [code] from [UpdateDownloader].
String downloadErrorMessage(String? code) {
  switch (code) {
    case 'checksum':
      return 'The downloaded update failed its integrity check. '
          'Please download it again.';
    case 'incomplete':
      return 'The download was interrupted before it finished. '
          'Tap Retry to resume where it stopped.';
    default:
      if (code != null && code.startsWith('http_')) {
        return 'Could not download the update (server responded '
            '${code.substring(5)}). Tap Retry to resume.';
      }
      return 'Could not download the update. Check your connection '
          'and tap Retry to resume where it stopped.';
  }
}
