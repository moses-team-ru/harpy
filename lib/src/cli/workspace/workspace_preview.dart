part of 'terminal_workspace.dart';

enum _PreviewFormat { text, dart, markdown, yaml, json, xml, properties, toml }

_PreviewFormat _filePreviewFormat(String filename) =>
    switch (path.basename(filename).toLowerCase()) {
      '.metadata' || '.clang-format' => _PreviewFormat.yaml,
      '.flutter-plugins-dependencies' ||
      '.firebaserc' ||
      'deno.lock' => _PreviewFormat.json,
      '.flutter-plugins' => _PreviewFormat.properties,
      'cargo.lock' || 'uv.lock' => _PreviewFormat.toml,
      _ => switch (path.extension(filename).toLowerCase()) {
        '.dart' => _PreviewFormat.dart,
        '.md' || '.markdown' => _PreviewFormat.markdown,
        '.yaml' || '.yml' || '.lock' => _PreviewFormat.yaml,
        '.json' || '.jsonc' || '.arb' => _PreviewFormat.json,
        '.xml' ||
        '.html' ||
        '.htm' ||
        '.plist' ||
        '.entitlements' ||
        '.storyboard' ||
        '.xcprivacy' ||
        '.svg' => _PreviewFormat.xml,
        '.properties' || '.xcconfig' => _PreviewFormat.properties,
        '.toml' => _PreviewFormat.toml,
        _ => _PreviewFormat.text,
      },
    };

List<_Line> _renderPreview(String source, _PreviewFormat format, int width) =>
    switch (format) {
      _PreviewFormat.markdown => _markdownPreview(source, width),
      _PreviewFormat.text => [
        for (final line in const LineSplitter().convert(source))
          _line(
            '  $line',
            line.startsWith('+')
                ? _added
                : line.startsWith('-')
                ? _removed
                : '',
          ),
      ],
      _ => _syntaxPreview(source, format),
    };

_Cell _previewCell(String text, [String tone = '']) {
  final expanded = text.replaceAll('\t', '  ');
  return (
    text: expanded,
    tone: tone,
    width: expanded.runes.fold(0, (width, rune) => width + _cells(rune)),
  );
}

List<_Line> _syntaxPreview(
  String source,
  _PreviewFormat format, {
  bool numbered = true,
}) {
  if (source.isEmpty) return [];
  final syntax = _previewSyntax[format]!;
  final rows = <_Line>[];
  List<_Cell> startRow() {
    final number = (rows.length + 1).toString().padLeft(4);
    return [_previewCell(numbered ? '  $number  ' : '  │ ', _muted)];
  }

  var row = startRow();
  void add(String text, String tone) {
    for (final (index, part) in text.split('\n').indexed) {
      if (index > 0) {
        rows.add(_columns(row));
        row = startRow();
      }
      if (part.isNotEmpty) row.add(_previewCell(part, tone));
    }
  }

  var cursor = 0;
  for (final token in syntax.tokens.allMatches(source)) {
    if (token.start > cursor) add(source.substring(cursor, token.start), '');
    final text = token.group(0)!;
    add(text, syntax.tone(token));
    cursor = token.end;
  }
  if (cursor < source.length) add(source.substring(cursor), '');
  rows.add(_columns(row));
  return rows;
}

final _markdownFence = RegExp(r'^(\x60{3,}|~{3,})\s*([\w+-]*)');
final _markdownHeading = RegExp(r'^#{1,6}\s+(.+?)\s*#*$');
final _markdownList = RegExp(r'^(\s*)([-+*]|\d+\.)\s+(.*)$');
final _markdownTask = RegExp(r'^\[([ xX])\]\s+(.*)$');
final _markdownInline = RegExp(
  r'(\x60+)([^\x60]+)\1|\*\*([^*]+)\*\*|__([^_]+)__|'
  r'\*([^*]+)\*|(?<!\w)_([^_]+)_(?!\w)|\[([^\]]+)\]\(([^()\s]+)\)',
);

List<_Cell> _markdownSpans(String text, String tone) {
  final cells = <_Cell>[];
  var cursor = 0;
  for (final match in _markdownInline.allMatches(text)) {
    if (match.start > cursor) {
      cells.add(_previewCell(text.substring(cursor, match.start), tone));
    }
    final code = match.group(2);
    final bold = match.group(3) ?? match.group(4);
    final emphasis = match.group(5) ?? match.group(6);
    if (code != null) {
      cells.add(_previewCell(code, '$_surface$_warning'));
    } else if (bold != null || emphasis != null) {
      cells.add(_previewCell(bold ?? emphasis!, '$tone$_bold'));
    } else {
      cells.add(_previewCell(match.group(7)!, _blue));
      final target = match.group(8)!;
      if (target != match.group(7)) {
        cells.add(_previewCell(' ($target)', _muted));
      }
    }
    cursor = match.end;
  }
  if (cursor < text.length) {
    cells.add(_previewCell(text.substring(cursor), tone));
  }
  return cells;
}

List<_Line> _markdownPreview(String source, int width) {
  final rows = <_Line>[];
  final code = <String>[];
  String? fence;
  var language = '';
  void finishCode() {
    final format = _filePreviewFormat('code.$language');
    if (_previewSyntax.containsKey(format)) {
      rows.addAll(_syntaxPreview(code.join('\n'), format, numbered: false));
    } else {
      rows.addAll(code.map((line) => _line('  │ $line', '$_pane$_blue')));
    }
    code.clear();
  }

  for (final line in const LineSplitter().convert(source)) {
    final trimmed = line.trim();
    final marker = _markdownFence.firstMatch(trimmed);
    if (fence != null) {
      final closing = marker?.group(1);
      if (closing != null && trimmed == closing && closing.startsWith(fence)) {
        finishCode();
        fence = null;
      } else {
        code.add(line);
      }
      continue;
    }
    if (marker != null) {
      fence = marker.group(1);
      language = marker.group(2)!.toLowerCase();
      if (language.isNotEmpty) rows.add(_line('  ── $language', _muted));
      continue;
    }

    final heading = _markdownHeading.firstMatch(trimmed);
    final list = _markdownList.firstMatch(line);
    final spans = <_Cell>[];
    if (heading != null) {
      spans.addAll(_markdownSpans(heading.group(1)!, '$_accent$_bold'));
    } else if (trimmed.startsWith('>')) {
      spans
        ..add(_previewCell('│ ', _blue))
        ..addAll(_markdownSpans(trimmed.substring(1).trimLeft(), _muted));
    } else if (list != null) {
      final marker = list.group(2)!;
      final text = list.group(3)!;
      final task = _markdownTask.firstMatch(text);
      final bullet = task == null
          ? (marker.endsWith('.') ? marker : '•')
          : task.group(1) == ' '
          ? '☐'
          : '☑';
      final indent = list.group(1)!;
      spans
        ..add(_previewCell('$indent$bullet ', _accent))
        ..addAll(_markdownSpans(task?.group(2) ?? text, ''));
    } else {
      spans.addAll(_markdownSpans(trimmed, ''));
    }
    rows.addAll(_wrapPreview(spans, max(1, width - 2)));
  }
  if (fence != null) finishCode();
  return rows;
}

Iterable<_Line> _wrapPreview(List<_Cell> spans, int width) sync* {
  var row = [_previewCell('  ')];
  var used = 0;
  final pieces = RegExp(r'\s+|\S+');
  for (final span in spans) {
    for (final piece in pieces.allMatches(span.text)) {
      final word = _previewCell(piece.group(0)!, span.tone);
      final whitespace = word.text.trim().isEmpty;
      if (whitespace && (used == 0 || used + word.width >= width)) continue;
      if (used > 0 && used + word.width > width) {
        yield _columns(row);
        row = [_previewCell('  ')];
        used = 0;
      }
      if (word.width <= width) {
        row.add(word);
        used += word.width;
        continue;
      }
      for (final rune in word.text.runes) {
        final cell = _previewCell(String.fromCharCode(rune), span.tone);
        if (used > 0 && used + cell.width > width) {
          yield _columns(row);
          row = [_previewCell('  ')];
          used = 0;
        }
        row.add(cell);
        used += cell.width;
      }
    }
  }
  yield _columns(row);
}
