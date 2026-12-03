part of 'terminal_workspace.dart';

final _dartTokens = RegExp(
  [
    r'//[^\r\n]*',
    r'/\*[\s\S]*?(?:\*/|$)',
    r'r?"""[\s\S]*?(?:"""|$)',
    r"r?'''[\s\S]*?(?:'''|$)",
    r'''r?"(?:\\.|[^"\\\r\n])*"''',
    r"r?'(?:\\.|[^'\\\r\n])*'",
    r'\b(?:0[xX][0-9a-fA-F_]+|\d[0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?)',
    r'[a-zA-Z_$][\w$]*',
  ].join('|'),
);

const _dartKeywords = {
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'base',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'covariant',
  'default',
  'deferred',
  'do',
  'else',
  'enum',
  'export',
  'extends',
  'extension',
  'external',
  'factory',
  'false',
  'final',
  'finally',
  'for',
  'get',
  'hide',
  'if',
  'implements',
  'import',
  'in',
  'interface',
  'is',
  'late',
  'library',
  'mixin',
  'new',
  'null',
  'of',
  'on',
  'operator',
  'part',
  'required',
  'rethrow',
  'return',
  'sealed',
  'set',
  'show',
  'static',
  'super',
  'switch',
  'sync',
  'this',
  'throw',
  'true',
  'try',
  'typedef',
  'var',
  'void',
  'when',
  'while',
  'with',
  'yield',
};

String _dartTone(String token) {
  if (token.startsWith('/')) return _muted;
  if (token.contains('"') || token.contains("'")) return _added;
  if (_dartKeywords.contains(token)) return '$_violet$_bold';
  final first = token.codeUnitAt(0);
  if (first >= 48 && first <= 57) return _warning;
  if (first >= 65 && first <= 90) return _blue;
  return '';
}

typedef _PreviewSyntax = ({
  RegExp tokens,
  String Function(RegExpMatch token) tone,
});

const _doubleQuoted = r'"(?:\\.|[^"\\\r\n])*"';
const _configNumbers =
    r'(?<![\w./-])[-+]?(?:0[xX][0-9a-fA-F_]+|\d[\d_]*(?:\.[\d_]+)?(?:[eE][-+]?\d+)?)(?=$|[\s,\]}#])';
const _configScalars = r'(?<![\w./-])(?:true|false|null|~)(?=$|[\s,\]}#])';

final _previewSyntax = <_PreviewFormat, _PreviewSyntax>{
  _PreviewFormat.dart: (
    tokens: _dartTokens,
    tone: (token) => _dartTone(token.group(0)!),
  ),
  _PreviewFormat.yaml: _previewRules([
    (r'(?<!\S)#[^\r\n]*', _muted),
    (
      r'(?<![^\s,{])[\w.@/-]+(?:[ \t]+[\w.@/-]+)*(?=[ \t]*:(?:[ \t\r\n,\]}]|$))',
      _violet,
    ),
    (
      '$_doubleQuoted'
          r"(?=[ \t]*:)|'(?:''|[^'\r\n])*'(?=[ \t]*:)",
      _violet,
    ),
    (_doubleQuoted, _added),
    (r"'(?:''|[^'\r\n])*'", _added),
    (r'(?<!\S)[&*!][\w./-]+', _blue),
    (_configScalars, _blue),
    (_configNumbers, _warning),
    (
      r'^(?:---|\.\.\.)(?=[ \t\r\n]|$)|(?<!\S)[>|][+-]?[1-9]?(?=[ \t\r\n]|$)',
      _accent,
    ),
    (r'(?<!\S)[?:-](?=[ \t\r\n])|[{}\[\],]', _muted),
  ]),
  _PreviewFormat.json: _previewRules([
    (r'//[^\r\n]*|/\*[\s\S]*?(?:\*/|$)', _muted),
    (
      '$_doubleQuoted'
          r'(?=\s*:)',
      _violet,
    ),
    (_doubleQuoted, _added),
    (_configScalars, _blue),
    (_configNumbers, _warning),
    (r'[{}\[\]:,]', _muted),
  ]),
  _PreviewFormat.xml: _previewRules([
    (r'<!--[\s\S]*?(?:-->|$)', _muted),
    (r'<!\[CDATA\[[\s\S]*?(?:\]\]>|$)', _added),
    (r'</?[A-Za-z_][\w.:/-]*|<\?[\w.-]+|<!DOCTYPE', _blue),
    (r'[A-Za-z_][\w.:-]*(?=\s*=)', _violet),
    (_doubleQuoted, _added),
    (r"'[^'\r\n]*'", _added),
    (r'&(?:[\w.-]+|#[xX]?[0-9a-fA-F]+);', _warning),
  ]),
  _PreviewFormat.properties: _previewRules([
    (r'^[ \t]*(?:[#!]|//)[^\r\n]*', _muted),
    (r'^[ \t]*[\w.-]+(?=[ \t]*[:=])', _violet),
    (_doubleQuoted, _added),
    (_configScalars, _blue),
    (_configNumbers, _warning),
  ]),
  _PreviewFormat.toml: _previewRules([
    (r'#[^\r\n]*', _muted),
    (r'^[ \t]*\[\[?[^\]\r\n]+\]\]?', _blue),
    (r'[A-Za-z_][\w.-]*(?=[ \t]*=)', _violet),
    (
      '$_doubleQuoted'
          r"(?=[ \t]*=)|'[^'\r\n]*'(?=[ \t]*=)",
      _violet,
    ),
    (
      r'"""[\s\S]*?(?:"""|$)|'
          r"'''[\s\S]*?(?:'''|$)",
      _added,
    ),
    (_doubleQuoted, _added),
    (r"'[^'\r\n]*'", _added),
    (_configScalars, _blue),
    (_configNumbers, _warning),
  ]),
};

_PreviewSyntax _previewRules(List<(String, String)> rules) {
  final tokens = RegExp(
    [
      for (final (i, (pattern, _)) in rules.indexed) '(?<token$i>$pattern)',
    ].join('|'),
    multiLine: true,
  );
  return (
    tokens: tokens,
    tone: (token) {
      for (final (i, (_, tone)) in rules.indexed) {
        if (token.namedGroup('token$i') != null) return tone;
      }
      return '';
    },
  );
}
