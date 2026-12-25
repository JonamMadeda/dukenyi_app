import 'dart:convert';

import 'package:archive/archive.dart';

/// Web: gzip+base64 via pure-Dart `package:archive` so IndexedDB backups stay
/// compact without `dart:io`.
Map<String, Object?> compressJsonMap(Map<String, Object?> data) => {
      'encoding': 'gzip',
      'payload': base64Encode(
        GZipEncoder().encodeBytes(utf8.encode(jsonEncode(data))),
      ),
    };

/// Web has no background isolate for this; compression there is
/// already via the pure-Dart encoder and snapshots are small.
Future<Map<String, Object?>> compressJsonMapAsync(
        Map<String, Object?> data) async =>
    compressJsonMap(data);

Map<String, Object?> decompressJsonMap(Map<String, Object?> stored) {
  final payload = stored['payload'] as String;
  final text = stored['encoding'] == 'gzip'
      ? utf8.decode(GZipDecoder().decodeBytes(base64Decode(payload)))
      : payload;
  return Map<String, Object?>.from(jsonDecode(text) as Map);
}
