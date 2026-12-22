import 'dart:convert';

/// Web fallback: no dart:io gzip available, store plain JSON payload.
Map<String, Object?> compressJsonMap(Map<String, Object?> data) => {
      'encoding': 'plain',
      'payload': jsonEncode(data),
    };

Map<String, Object?> decompressJsonMap(Map<String, Object?> stored) {
  if (stored['encoding'] == 'gzip') {
    throw const FormatException('Gzipped backup cannot be read on web.');
  }
  return Map<String, Object?>.from(jsonDecode(stored['payload'] as String) as Map);
}
