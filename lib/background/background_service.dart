import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the Android process in the foreground while a long operation
/// (update download, cloud sync) runs, so locking the screen does not
/// freeze/stop it. Backed by the native BackgroundSyncService; every
/// call is a safe no-op off Android or if the channel is unavailable —
/// background execution must never break the operation it protects.
class BackgroundService {
  const BackgroundService._();

  static const _channel = MethodChannel('dukenyi/background_service');
  static const _workerChannel = MethodChannel('dukenyi/background_sync_worker');

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void setBackgroundSyncHandler(Future<bool> Function()? handler) {
    if (!_supported) return;
    if (handler == null) {
      _workerChannel.setMethodCallHandler(null);
      return;
    }
    _workerChannel.setMethodCallHandler((call) async {
      if (call.method == 'runBackgroundSync') {
        try {
          return await handler();
        } catch (_) {
          return false;
        }
      }
      return null;
    });
  }

  static Future<void> notifyHeadlessSyncDone(bool ok) async {
    if (!_supported) return;
    try {
      await _workerChannel.invokeMethod<void>('backgroundSyncDone', {'ok': ok});
    } catch (_) {}
  }

  static Future<void> scheduleBackgroundSync() async {
    if (!_supported) return;
    try {
      await _workerChannel.invokeMethod<void>('scheduleBackgroundSync');
    } catch (_) {}
  }

  static Future<void> cancelBackgroundSync() async {
    if (!_supported) return;
    try {
      await _workerChannel.invokeMethod<void>('cancelBackgroundSync');
    } catch (_) {}
  }

  static Future<void> setForeground(bool active) async {
    if (!_supported) return;
    try {
      await _workerChannel.invokeMethod<void>('setForeground', {'active': active});
    } catch (_) {}
  }

  static Future<void> requestNotificationPermission() async {
    if (!_supported) return;
    try {
      await _workerChannel.invokeMethod<void>('requestNotificationPermission');
    } catch (_) {}
  }

  /// Starts (or updates) the foreground service with [text] and an
  /// optional 0–100 [progress] shown in its notification.
  static Future<void> start(String text, {int? progress}) =>
      _invoke('start', text, progress);

  /// Updates the running service's notification text/progress.
  static Future<void> update(String text, {int? progress}) =>
      _invoke('update', text, progress);

  static Future<void> stop() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // No-op: nothing running, or no native handler (tests/web).
    }
  }

  static Future<void> _invoke(String method, String text, int? progress) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>(method, {
        'text': text,
        'progress': progress ?? -1,
      });
    } catch (_) {
      // No-op: never break the download/sync this protects.
    }
  }
}
