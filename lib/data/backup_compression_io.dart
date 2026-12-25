import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// Native: gzip+base64 the JSON payload. Shop snapshot JSON compresses
/// roughly 5–10x, which keeps rolling on-device backups small.
Map<String, Object?> compressJsonMap(Map<String, Object?> data) => {
      'encoding': 'gzip',
      'payload':
          base64Encode(GZipCodec().encode(utf8.encode(jsonEncode(data)))),
    };

/// Compresses on a background isolate: gzipping a full shop snapshot
/// on the UI isolate blocks rendering for tens to hundreds of
/// milliseconds, which froze the startup spinner whenever a daily
/// backup was due. Falls back to inline compression if the isolate
/// cannot run.
Future<Map<String, Object?>> compressJsonMapAsync(
    Map<String, Object?> data) async {
  try {
    return await Isolate.run(() => compressJsonMap(data));
  } catch (_) {
    return compressJsonMap(data);
  }
}

Map<String, Object?> decompressJsonMap(Map<String, Object?> stored) {
  final payload = stored['payload'] as String;
  final text = stored['encoding'] == 'gzip'
      ? utf8.decode(GZipCodec().decode(base64Decode(payload)))
      : payload;
  return Map<String, Object?>.from(jsonDecode(text) as Map);
}
