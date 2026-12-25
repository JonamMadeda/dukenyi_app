import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'canonical_json.dart';
import 'shop_snapshot.dart';

class EncryptedBackupException extends FormatException {
  const EncryptedBackupException(super.message);
}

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
/// app builds still decode (without checksum protection). When a
/// [passphrase] is supplied, the backup is wrapped in an AES-encrypted
/// ZIP container.
class ShopBackup {
  static bool isEncrypted(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map && value['format'] == 'dukenyi-backup-encrypted';
    } catch (_) {
      return false;
    }
  }

  static Uint8List encode(
    ShopSnapshot snapshot, {
    String? shopId,
    String? sourceDatabase,
    String? deviceId,
    String? appVersion,
    String? passphrase,
  }) {
    final data = snapshot.toJson();
    final plain = utf8.encode(jsonEncode({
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
    }));
    final cleanPassphrase = passphrase?.trim() ?? '';
    if (cleanPassphrase.isEmpty) {
      return Uint8List.fromList(plain);
    }
    final archive = Archive()
      ..addFile(ArchiveFile('dukenyi-backup.json', plain.length, plain));
    final encryptedZip = ZipEncoder(password: cleanPassphrase).encode(archive);
    return Uint8List.fromList(
      utf8.encode(jsonEncode({
        'format': 'dukenyi-backup-encrypted',
        'version': 1,
        'cipher': 'zip-aes',
        'payload': base64Encode(encryptedZip),
      })),
    );
  }

  static DecodedShopBackup decodeWithInfo(
    List<int> bytes, {
    String? passphrase,
  }) {
    final Object? value;
    try {
      value = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const FormatException('This is not a readable Dukenyi backup.');
    }
    if (value is Map && value['format'] == 'dukenyi-backup-encrypted') {
      final cleanPassphrase = passphrase?.trim() ?? '';
      if (cleanPassphrase.isEmpty) {
        throw const EncryptedBackupException(
          'This backup is password-protected. Enter its passphrase to restore.',
        );
      }
      final payload = value['payload'];
      if (payload is! String) {
        throw const FormatException('Encrypted backup is damaged.');
      }
      try {
        final archive = ZipDecoder().decodeBytes(
          base64Decode(payload),
          password: cleanPassphrase,
          verify: true,
        );
        final inner = archive.files.firstWhere(
          (f) => f.name == 'dukenyi-backup.json',
        );
        return decodeWithInfo(inner.content as List<int>);
      } catch (_) {
        throw const EncryptedBackupException(
          'Wrong backup passphrase or damaged backup file.',
        );
      }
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

  static ShopSnapshot decode(List<int> bytes, {String? passphrase}) =>
      decodeWithInfo(bytes, passphrase: passphrase).snapshot;
}
