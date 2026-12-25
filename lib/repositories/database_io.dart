import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

import '../data/backup_status_store.dart';

Future<Database> openShopDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  return databaseFactoryIo.openDatabase('${directory.path}/$name');
}

Future<void> deleteShopDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  await databaseFactoryIo.deleteDatabase('${directory.path}/$name');
}

/// Moves the legacy global `dukenyi.db` (and its `.backups` companion) to
/// [targetName] when upgrading an existing single-shop installation to
/// shop-scoped databases. No-op if [targetName] already exists or if the
/// legacy database belongs to a different shop.
Future<void> migrateLegacyShopDatabaseIfNeeded(
  String targetName, {
  String? expectedShopId,
}) async {
  if (targetName == 'dukenyi.db') return;
  try {
    final directory = await getApplicationSupportDirectory();
    final targetFile = File('${directory.path}/$targetName');
    final legacyFile = File('${directory.path}/dukenyi.db');
    if (targetFile.existsSync() || !legacyFile.existsSync()) return;
    final prefs = await BackupStatusStore.get(shopId: expectedShopId);
    if (prefs.activeShopId != null &&
        expectedShopId != null &&
        prefs.activeShopId != expectedShopId) {
      return;
    }
    await legacyFile.rename(targetFile.path);
    final legacyBackups = File('${directory.path}/dukenyi.db.backups');
    final targetBackups = File('${directory.path}/$targetName.backups');
    if (legacyBackups.existsSync() && !targetBackups.existsSync()) {
      await legacyBackups.rename(targetBackups.path);
    }
  } catch (_) {
    // Migration is best-effort; caller opens targetName directly if skipped.
  }
}
