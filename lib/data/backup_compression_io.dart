import 'dart:convert';
import 'dart:io';

/// Native: gzip+base64 the JSON payload. Shop snapshot JSON compresses
/// roughly 5–10x, which keeps rolling on-device backups small.
Map<String, Object?> compressJsonMap(Map<String, Object?> data) => {
      'encoding': 'gzip',
      'payload':
          base64Encode(GZipCodec().encode(utf8.encode(jsonEncode(data)))),
    };

Map<String, Object?> decompressJsonMap(Map<String, Object?> stored) {
  final payload = stored['payload'] as String;
  final text = stored['encoding'] == 'gzip'
      ? utf8.decode(GZipCodec().decode(base64Decode(payload)))
      : payload;
  return Map<String, Object?>.from(jsonDecode(text) as Map);
}
