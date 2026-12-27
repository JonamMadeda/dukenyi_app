import 'package:shared_preferences/shared_preferences.dart';

import 'ids.dart';

/// Small sync/backup bookkeeping persisted in SharedPreferences: which
/// device this is, what cloud snapshot hash it last pushed, the merge
/// generation it has adopted, the event cursor, and when the user last
/// exported a file.
///
/// Sync fields (hash, generation, cursor, last push) are scoped per shop
/// (`key:shopId`) so signing in to a different shop on the same phone can
/// never inherit another shop's cursor. Device id, last export, and last
/// local backup are device-global. All methods degrade gracefully
/// (returning defaults) if preferences are unavailable, e.g. in tests.
class BackupStatus {
  final String? deviceId;
  final DateTime? lastCloudPushAt;
  final String? lastPushedHash;
  final int? generation;
  final DateTime? lastExportAt;
  final DateTime? lastLocalBackupAt;

  /// Last applied server event sequence, and the snapshot generation it
  /// belongs to. Null cursor = event sync not yet baselined on this device.
  final int? eventCursor;
  final int? eventGeneration;

  /// The shop this device last synced (global, not scoped). Used to refuse
  /// silently merging one shop's local records into a different shop.
  final String? activeShopId;
  const BackupStatus({
    this.deviceId,
    this.lastCloudPushAt,
    this.lastPushedHash,
    this.generation,
    this.lastExportAt,
    this.lastLocalBackupAt,
    this.eventCursor,
    this.eventGeneration,
    this.activeShopId,
  });
}

class BackupStatusStore {
  const BackupStatusStore._();
  static const _deviceIdKey = 'sync_device_id';
  static const _lastPushAtKey = 'sync_last_push_at';
  static const _lastHashKey = 'sync_last_pushed_hash';
  static const _generationKey = 'sync_generation';
  static const _lastExportKey = 'backup_last_export_at';
  static const _lastLocalKey = 'backup_last_local_at';
  static const _eventCursorKey = 'sync_event_cursor';
  static const _eventGenerationKey = 'sync_event_generation';
  static const _activeShopKey = 'sync_active_shop_id';
  static const _attendantTipsKey = 'attendant_tips_dismissed';

  static String _scoped(String key, String? shopId) =>
      (shopId == null || shopId.isEmpty) ? key : '$key:$shopId';

  static Future<BackupStatus> get({String? shopId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return BackupStatus(
        deviceId: prefs.getString(_deviceIdKey),
        lastCloudPushAt: DateTime.tryParse(
            prefs.getString(_scoped(_lastPushAtKey, shopId)) ?? ''),
        lastPushedHash: prefs.getString(_scoped(_lastHashKey, shopId)),
        generation: prefs.getInt(_scoped(_generationKey, shopId)),
        lastExportAt: DateTime.tryParse(prefs.getString(_lastExportKey) ?? ''),
        lastLocalBackupAt:
            DateTime.tryParse(prefs.getString(_lastLocalKey) ?? ''),
        eventCursor: prefs.getInt(_scoped(_eventCursorKey, shopId)),
        eventGeneration: prefs.getInt(_scoped(_eventGenerationKey, shopId)),
        activeShopId: prefs.getString(_activeShopKey),
      );
    } catch (_) {
      return const BackupStatus();
    }
  }

  /// Stable per-install device ID, created on first use.
  static Future<String> deviceId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_deviceIdKey);
      if (existing != null && existing.isNotEmpty) return existing;
      final id = newUuid();
      await prefs.setString(_deviceIdKey, id);
      return id;
    } catch (_) {
      return 'unknown-device';
    }
  }

  static Future<void> recordCloudPush(DateTime at, String hash, int generation,
      {String? shopId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _scoped(_lastPushAtKey, shopId), at.toIso8601String());
      await prefs.setString(_scoped(_lastHashKey, shopId), hash);
      await prefs.setInt(_scoped(_generationKey, shopId), generation);
      if (shopId != null && shopId.isNotEmpty) {
        await prefs.setString(_activeShopKey, shopId);
      }
    } catch (_) {}
  }

  static Future<void> recordActiveShop(String shopId) async {
    if (shopId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeShopKey, shopId);
    } catch (_) {}
  }

  static Future<void> ensureActiveShop(String shopId) async {
    if (shopId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_activeShopKey);
      if (existing == null || existing.isEmpty) {
        await prefs.setString(_activeShopKey, shopId);
      }
    } catch (_) {}
  }

  static Future<void> recordExport(DateTime at) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastExportKey, at.toIso8601String());
    } catch (_) {}
  }

  static Future<void> recordEventCursor(int cursor, int generation,
      {String? shopId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_scoped(_eventCursorKey, shopId), cursor);
      await prefs.setInt(_scoped(_eventGenerationKey, shopId), generation);
    } catch (_) {}
  }

  /// Whether the attendant first-run tips card has been dismissed on
  /// this device (device-global, like the device id).
  static Future<bool> attendantTipsDismissed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_attendantTipsKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> dismissAttendantTips() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_attendantTipsKey, true);
    } catch (_) {}
  }

  static Future<void> recordLocalBackup(DateTime at) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastLocalKey, at.toIso8601String());
    } catch (_) {}
  }
}
