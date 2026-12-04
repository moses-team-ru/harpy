import 'dart:convert';

/// Rejects duplicate object keys and deep or ambiguous JSON structures.
///
/// The caller should enforce a byte limit and use the regular Dart JSON decoder
/// for the result. Dart's decoder otherwise silently keeps the last value of
/// duplicate keys, including keys expressed with equivalent escape sequences.
void requireUniqueJsonKeys(String source) =>
    _UniqueJsonScanner(source).verify();

final class _UniqueJsonScanner {
  _UniqueJsonScanner(this.source);

  final String source;
  int _offset = 0;

  static final _whitespace = RegExp(r'[ \r\n\t]*');
  static final _literal = RegExp(
    r'(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)',
  );

  void verify() {
    _value(0);
    _skipSpace();
    if (_offset != source.length) _invalid();
  }

  void _skipSpace() =>
      _offset = _whitespace.matchAsPrefix(source, _offset)!.end;

  void _skipLiteral() {
    final token = _literal.matchAsPrefix(source, _offset);
    if (token == null) _invalid();
    _offset = token.end;
  }

  String? _string({required bool key}) {
    final start = _offset++;
    while (_offset < source.length) {
      final character = source.codeUnitAt(_offset++);
      if (character == 0x22) {
        return key
            ? jsonDecode(source.substring(start, _offset)) as String
            : null;
      }
      if (character == 0x5c) _offset++;
    }
    _invalid();
  }

  bool _consume(String token) {
    _skipSpace();
    if (!source.startsWith(token, _offset)) return false;
    _offset += token.length;
    return true;
  }

  void _value(int depth) {
    if (depth > 64) _invalid();
    if (_consume('{')) {
      if (_consume('}')) return;
      final keys = <String>{};
      do {
        _skipSpace();
        if (!source.startsWith('"', _offset)) _invalid();
        final key = _string(key: true)!;
        if (!keys.add(key) || !_consume(':')) _invalid();
        _value(depth + 1);
      } while (_consume(','));
      if (!_consume('}')) _invalid();
    } else if (_consume('[')) {
      if (_consume(']')) return;
      do {
        _value(depth + 1);
      } while (_consume(','));
      if (!_consume(']')) _invalid();
    } else if (source.startsWith('"', _offset)) {
      _string(key: false);
    } else {
      _skipLiteral();
    }
  }

  Never _invalid() => throw const FormatException('Invalid or ambiguous JSON');
}
