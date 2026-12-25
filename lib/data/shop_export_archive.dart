import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'shop_csv.dart';
import 'shop_snapshot.dart';

Uint8List shopDataExportArchive(
  ShopSnapshot snapshot, {
  required Uint8List backupBytes,
  String? passphrase,
}) {
  final archive = Archive();
  archive.addFile(
      ArchiveFile('dukenyi-backup.json', backupBytes.length, backupBytes));
  for (final entry in shopDataCsvFiles(snapshot).entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final cleanPassphrase = passphrase?.trim() ?? '';
  return Uint8List.fromList(
    ZipEncoder(password: cleanPassphrase.isEmpty ? null : cleanPassphrase)
        .encode(archive),
  );
}
