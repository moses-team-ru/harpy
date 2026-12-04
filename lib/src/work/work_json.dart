import 'dart:convert';

import 'package:crypto/crypto.dart';

const _maxBytes = 1024 * 1024;
const _maxDepth = 32;

/// Validates, detaches and sorts a small JSON object before hashing or writing.
String encodeWorkJson(Map<String, Object?> value) {
  final encoded = jsonEncode(_normalize(value, 0));
  if (utf8.encode(encoded).length > _maxBytes) {
    throw const FormatException('Work data exceeds the size limit.');
  }
  return encoded;
}

/// Decodes work data as immutable JSON, including nested values.
Map<String, Object?> decodeWorkJson(String encoded) =>
    _normalize(jsonDecode(encoded), 0)! as Map<String, Object?>;

/// Computes an input digest independent of JSON member insertion order.
String workJsonDigest(String encoded) =>
    sha256.convert(utf8.encode(encoded)).toString();

Object? _normalize(Object? value, int depth) {
  if (depth > _maxDepth) {
    throw const FormatException('Work data exceeds the nesting limit.');
  }
  return switch (value) {
    null || String() || bool() || int() => value,
    double() when value.isFinite => value,
    List<Object?>() => List<Object?>.unmodifiable(
      value.map((element) => _normalize(element, depth + 1)),
    ),
    Map<String, Object?>() => Map<String, Object?>.unmodifiable({
      for (final key in value.keys.toList()..sort())
        key: _normalize(value[key], depth + 1),
    }),
    _ => throw const FormatException('Work data must be a JSON object.'),
  };
}
