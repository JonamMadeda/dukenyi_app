import 'dart:convert';
import 'dart:typed_data';

import 'canonical_json.dart';
import 'shop_snapshot.dart';

/// Metadata carried in a backup file envelope.
class ShopBackupInfo {
  final int version;
  final DateTime? createdAt;
  final String? shopId;

  /// Which logical database the backup came from ('live' / 'demo' / null).
  final String? sourceDatabase;
  final Map<String, int> counts;

  /// True for pre-expenses v1 backups, whose snapshot has no expense
  /// records at all (they cannot be recovered from the file).
  final bool legacyWithoutExpenses;
  const ShopBackupInfo({
    required this.version,
    this.createdAt,
    this.shopId,
    this.sourceDatabase,
    this.counts = const {},
    this.legacyWithoutExpenses = false,
  });
}

class DecodedShopBackup {
  final ShopSnapshot snapshot;
  final ShopBackupInfo info;
  const DecodedShopBackup(this.snapshot, this.info);
}

/// Portable shop backup file.
///
/// Version 2 (current) embeds the shop id, source database, record counts
/// and a SHA-256 checksum of the canonical snapshot data, so a damaged or
/// tampered file — or one belonging to a different shop/database — is
/// rejected before anything is restored. Version 1 files written by older
/// app builds still decode (without checksum protection).
class ShopBackup {
  static Uint8List encode(
    ShopSnapshot snapshot, {
    String? shopId,
    String? sourceDatabase,
    String? deviceId,
    String? appVersion,
  }) {
    final data = snapshot.toJson();
    return Uint8List.fromList(
      utf8.encode(jsonEncode({
        'format': 'dukenyi-backup',
        'version': 2,
        'createdAt': DateTime.now().toIso8601String(),
        if (shopId != null) 'shopId': shopId,
        if (sourceDatabase != null) 'sourceDatabase': sourceDatabase,
        if (deviceId != null) 'deviceId': deviceId,
        if (appVersion != null) 'appVersion': appVersion,
        'checksum': canonicalJsonHash(data),
        'counts': snapshot.recordCounts,
        'data': data,
      })),
    );
  }

  static DecodedShopBackup decodeWithInfo(List<int> bytes) {
    final Object? value;
    try {
      value = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const FormatException('This is not a readable Dukenyi backup.');
    }
    if (value is! Map ||
        value['format'] != 'dukenyi-backup' ||
        value['data'] is! Map) {
      throw const FormatException('Unsupported shop backup.');
    }
    final version = value['version'];
    if (version != 1 && version != 2) {
      throw const FormatException('Unsupported shop backup version.');
    }
    final data = Map<String, Object?>.from(value['data'] as Map);
    final snapshot = ShopSnapshot.fromJson(data);
    if (version == 2) {
      final checksum = value['checksum'];
      if (checksum is! String || checksum != canonicalJsonHash(data)) {
        throw const FormatException(
            'Backup file is damaged or was altered. Choose another backup.');
      }
      final counts = value['counts'];
      if (counts is Map) {
        final expected = snapshot.recordCounts;
        for (final e in expected.entries) {
          if (counts[e.key] != e.value) {
            throw const FormatException(
                'Backup file is damaged or was altered. Choose another backup.');
          }
        }
      }
    }
    return DecodedShopBackup(
      snapshot,
      ShopBackupInfo(
        version: version as int,
        createdAt: DateTime.tryParse('${value['createdAt'] ?? ''}'),
        shopId: value['shopId'] as String?,
        sourceDatabase: value['sourceDatabase'] as String?,
        counts: snapshot.recordCounts,
        legacyWithoutExpenses: version == 1 && data['version'] == 1,
      ),
    );
  }

  static ShopSnapshot decode(List<int> bytes) => decodeWithInfo(bytes).snapshot;
}
