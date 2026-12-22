import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Deterministic JSON encoding: object keys are sorted recursively so two
/// equal values always produce the same string (and therefore the same
/// hash) regardless of key order on the wire or in Postgres `jsonb`.
/// The TypeScript Function implements the identical algorithm.
String canonicalJsonEncode(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return jsonEncode(value);
  }
  if (value is List) {
    return '[${value.map(canonicalJsonEncode).join(',')}]';
  }
  if (value is Map) {
    final entries = [
      for (final e in value.entries) MapEntry(e.key.toString(), e.value)
    ]..sort((a, b) => a.key.compareTo(b.key));
    return '{${entries.map((e) => '${jsonEncode(e.key)}:${canonicalJsonEncode(e.value)}').join(',')}}';
  }
  throw ArgumentError('Value is not JSON encodable: ${value.runtimeType}');
}

/// SHA-256 hex digest of the canonical encoding of [value].
String canonicalJsonHash(Object? value) =>
    sha256.convert(utf8.encode(canonicalJsonEncode(value))).toString();
