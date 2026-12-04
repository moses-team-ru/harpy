part of 'terminal_workspace.dart';

typedef _MarkdownLink = ({int number, void Function() open});
typedef _ChatSpan = ({String text, String tone, _MarkdownLink? link});

List<md.Node> _parseMarkdown(String source) =>
    md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parseLines([
      for (final line in source.replaceAll('\r\n', '\n').split('\n'))
        line.replaceAll(_unsafeTerminalCharacters, ' '),
    ]);

List<_Line> _markdownRows(
  List<md.Node> nodes,
  int width, {
  required _Cell speaker,
  required _MarkdownLink? Function(String) link,
}) {
  final rows = <_Line>[];
  var first = true;

  List<_ChatSpan> inline(
    Iterable<md.Node> nodes, [
    String tone = '',
    _MarkdownLink? active,
  ]) => [
    for (final node in nodes)
      if (node is md.Element)
        ...switch (node.tag) {
          'code' => [
            (text: node.textContent, tone: '$_surface$_warning', link: active),
          ],
          'strong' => inline(node.children ?? [], '$tone$_bold', active),
          'em' => inline(node.children ?? [], '$tone\x1b[3m', active),
          'del' => inline(node.children ?? [], '$tone\x1b[9m', active),
          'br' => [(text: '\n', tone: tone, link: active)],
          'img' => [
            (text: node.attributes['alt'] ?? '', tone: tone, link: active),
          ],
          'a' => [
            if (link(node.attributes['href'] ?? '') case final target?) ...[
              ...inline(node.children ?? [], '$_blue\x1b[4m', target),
              (text: ' [${target.number}]', tone: _blue, link: target),
            ] else
              ...inline(node.children ?? [], tone, active),
          ],
          _ => inline(node.children ?? [], tone, active),
        }
      else
        (text: node.textContent, tone: tone, link: active),
  ];

  void paragraph(
    List<_ChatSpan> spans, {
    String prefix = '',
    String? continued,
    bool preserve = false,
  }) {
    final inset = _previewCell(first ? '  ' : '    ');
    var cells = <_Cell>[inset, if (first) speaker];
    var hits = <_LinkHit>[];
    var used = cells.fold(0, (width, cell) => width + cell.width);
    if (first && used + 2 > width) {
      rows.add(_columns(cells));
      cells = [_previewCell(' ' * min(4, max(0, width - 2)))];
      used = cells.first.width;
    }
    first = false;
    int addPrefix(String value) {
      final marker = _previewCell(value, _accent);
      if (marker.width + used + 2 <= width && marker.width != 0) {
        cells.add(marker);
        used += marker.width;
      }
      return used;
    }

    var start = addPrefix(prefix);
    void flush() {
      rows.add(_columns(cells, hits));
      cells = [_previewCell(' ' * min(4, max(0, width - 2)))];
      hits = [];
      used = cells.first.width;
      start = addPrefix(continued ?? ' ' * _previewCell(prefix).width);
    }

    final pieces = RegExp(r'\n|[^\S\n]+|\S+');
    for (final span in spans) {
      for (final match in pieces.allMatches(span.text)) {
        final text = match.group(0)!;
        if (text == '\n') {
          flush();
          continue;
        }
        final space = text.trim().isEmpty;
        final word = _previewCell(!preserve && space ? ' ' : text, span.tone);
        if (!preserve &&
            space &&
            (used == start || used + word.width >= width)) {
          continue;
        }
        if (!preserve && !space && used > start && used + word.width > width) {
          flush();
        }
        void append(_Cell cell) {
          if (span.link case final target?) {
            if (cell.width > 0) {
              hits.add((offset: used, width: cell.width, open: target.open));
            }
          }
          cells.add(cell);
          used += cell.width;
        }

        if (used + word.width <= width) {
          append(word);
        } else {
          for (final rune in word.text.runes) {
            if (used + _cells(rune) > width && used > start) flush();
            if (used + _cells(rune) <= width) {
              append(_previewCell(String.fromCharCode(rune), span.tone));
            }
          }
        }
      }
    }
    rows.add(_columns(cells, hits));
  }

  void block(md.Node node, {String prefix = ''}) {
    if (node is! md.Element) {
      paragraph(inline([node]), prefix: prefix);
      return;
    }
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        paragraph(inline(children, '$_accent$_bold'), prefix: '$prefix▸ ');
      case 'blockquote':
        for (final child in children) {
          block(child, prefix: '$prefix│ ');
        }
      case 'ol' || 'ul':
        var number = int.tryParse(node.attributes['start'] ?? '') ?? 1;
        for (final item in children.whereType<md.Element>()) {
          final marker = node.tag == 'ol' ? '${number++}. ' : '• ';
          final contents = item.children ?? const <md.Node>[];
          final nested = <md.Element>[];
          final text = <md.Node>[];
          for (final child in contents) {
            if (child is md.Element &&
                (child.tag == 'ol' || child.tag == 'ul')) {
              nested.add(child);
            } else {
              text.add(child);
            }
          }
          paragraph(inline(text), prefix: '$prefix$marker');
          for (final list in nested) {
            block(list, prefix: '$prefix  ');
          }
        }
      case 'pre':
        final code = children.whereType<md.Element>().firstOrNull;
        final language =
            code?.attributes['class']?.replaceFirst('language-', '') ?? '';
        if (language.isNotEmpty) {
          paragraph([
            (text: '── $language', tone: _muted, link: null),
          ], prefix: prefix);
        }
        for (final line in const LineSplitter().convert(node.textContent)) {
          paragraph(
            [(text: line, tone: '$_pane$_warning', link: null)],
            prefix: '$prefix│ ',
            continued: '$prefix│ ',
            preserve: true,
          );
        }
      case 'table':
        for (final section in children.whereType<md.Element>()) {
          for (final row in (section.children ?? []).whereType<md.Element>()) {
            paragraph([
              for (final (index, cell) in (row.children ?? []).indexed) ...[
                if (index > 0) (text: ' │ ', tone: _muted, link: null),
                ...inline([cell], section.tag == 'thead' ? _bold : ''),
              ],
            ], prefix: prefix);
          }
        }
      case 'hr':
        paragraph([
          (text: '────────', tone: _muted, link: null),
        ], prefix: prefix);
      default:
        paragraph(inline(children), prefix: prefix);
    }
  }

  for (final node in nodes) {
    if (rows.isNotEmpty) rows.add(_line(''));
    block(node);
  }
  if (rows.isEmpty) paragraph([]);
  return rows;
}
