part of 'terminal_workspace.dart';

typedef _Line = ({
  String text,
  String tone,
  List<_Cell> cells,
  List<_LinkHit> links,
  _Panel? panel,
  void Function()? action,
});
typedef _LinkHit = ({int offset, int width, void Function() open});
typedef _Cell = ({String text, String tone, int width});
typedef _Command = ({
  String group,
  String syntax,
  String description,
  void Function() run,
});
typedef _Hit = ({
  int top,
  int bottom,
  int left,
  int right,
  _Panel? panel,
  void Function() action,
});

const _base = '\x1b[0m\x1b[48;2;14;19;27m\x1b[38;2;222;231;237m';
const _pane = '\x1b[48;2;19;26;37m';
const _surface = '\x1b[48;2;24;33;46m';
const _button = '\x1b[48;2;36;49;66m\x1b[38;2;221;234;246m';
const _primaryAction = '\x1b[48;2;111;224;195m\x1b[38;2;14;27;30m';
const _divider = '\x1b[38;2;100;121;148m';
const _cardInputInset = 15;
const _cardFormHeight = 6;
const _bold = '\x1b[1m';
const _brand = '\x1b[1m\x1b[38;2;172;255;230m';
const _inputHint = '\x1b[38;2;184;190;199m';
const _muted = '\x1b[38;2;148;163;183m';
const _blue = '\x1b[38;2;135;192;255m';
const _violet = '\x1b[38;2;201;173;255m';
const _accent = '\x1b[38;2;111;224;195m';
const _warning = '\x1b[38;2;241;188;113m';
const _added = '\x1b[38;2;129;211;149m';
const _removed = '\x1b[38;2;251;150;155m';
const _selected = '\x1b[48;2;37;58;71m\x1b[38;2;226;245;240m';

final _unsafeTerminalCharacters = RegExp(
  r'[\x00-\x08\x0a-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
);

_Line _line(
  String text, [
  String tone = '',
  _Panel? panel,
  void Function()? action,
]) => (
  text: text,
  tone: tone,
  cells: const [],
  links: const [],
  panel: panel,
  action: action,
);

_Line _columns(List<_Cell> cells, [List<_LinkHit> links = const []]) =>
    (text: '', tone: '', cells: cells, links: links, panel: null, action: null);

_Line _inputLine(
  String prefix,
  String typed,
  String hint,
  int width,
  String tone,
  _Panel? panel,
  void Function()? action,
) {
  final leading = '$prefix$typed';
  final used = leading.runes.fold(0, (total, rune) => total + _cells(rune));
  return (
    text: '',
    tone: '',
    links: const [],
    cells: [
      (text: leading, tone: tone, width: used),
      (text: hint, tone: '$tone$_inputHint', width: max(0, width - used)),
    ],
    panel: panel,
    action: action,
  );
}

String _completionHint(String prefix, Iterable<String> choices) {
  final lower = prefix.toLowerCase();
  for (final choice in choices) {
    if (choice.length > prefix.length &&
        choice.toLowerCase().startsWith(lower)) {
      return choice.substring(prefix.length);
    }
  }
  return '';
}

String _fileTone(WorkspaceFile file) {
  if (file.directory) return _blue;
  return switch (_filePreviewFormat(file.path)) {
    _PreviewFormat.dart => _accent,
    _PreviewFormat.markdown => _violet,
    _PreviewFormat.text => switch (path.extension(file.path).toLowerCase()) {
      '.ts' || '.js' || '.py' || '.go' || '.rs' || '.rb' => _accent,
      '.txt' || '.rst' => _violet,
      '.db' || '.sqlite' || '.sqlite3' || '.sql' => _added,
      _ => '',
    },
    _ => _warning,
  };
}

String _gitTone(String status) {
  final state = status.trim();
  if (state.contains('U') || state == 'DD' || state == 'AA') return _removed;
  if (state == '??') return _blue;
  if (state.contains('D')) return _removed;
  if (state.contains('R') || state.contains('C')) return _violet;
  if (state.contains('A')) return _added;
  return _warning;
}

String _stageTone(TaskStage stage) => switch (stage) {
  TaskStage.backlog => _muted,
  TaskStage.active => _blue,
  TaskStage.review => _warning,
  TaskStage.done => _added,
};

String _feedbackTone(String text, {String fallback = _muted}) {
  if (text.startsWith('Error') ||
      text.contains('failed') ||
      text.contains('Could not') ||
      text.startsWith('Agent exited')) {
    return _removed;
  }
  if (text.contains('cancelled') || text.startsWith('Stopping')) {
    return _warning;
  }
  if (text.startsWith('Turn finished') || text.contains('passed')) {
    return _added;
  }
  return fallback;
}

(String, String, String) _checkStyle(_CheckState state) => switch (state) {
  _CheckState.ready => ('○', 'Ready', _muted),
  _CheckState.queued => ('○', 'Queued', _muted),
  _CheckState.running => ('●', 'Running', _blue),
  _CheckState.passed => ('✓', 'Passed', _added),
  _CheckState.failed => ('✕', 'Failed', _removed),
  _CheckState.cancelled => ('■', 'Cancelled', _warning),
  _CheckState.skipped => ('–', 'Skipped', _muted),
};

final _checkLogEscape = RegExp(r'\x1b\[[0-?]*[ -/]*[@-~]');
final _checkLogError = RegExp(
  r'^error\b|^unhandled exception|^could not|^no pubspec|\[E\]|some tests failed',
  caseSensitive: false,
);
final _checkLogWarning = RegExp(
  r'^warn(?:ing)?\b|^info\s*-|^earlier output truncated',
  caseSensitive: false,
);
final _checkLogSuccess = RegExp(
  'No issues found|All tests passed',
  caseSensitive: false,
);

Iterable<_Line> _checkLogRows(String raw, int width) {
  final line = raw.replaceAll(_checkLogEscape, '');
  final message = line.trimLeft();
  final tone = _checkLogError.hasMatch(message)
      ? _removed
      : _checkLogWarning.hasMatch(message)
      ? _warning
      : _checkLogSuccess.hasMatch(message)
      ? _added
      : '';
  return _wrap(line, max(1, width - 2)).map((line) => _line('  $line', tone));
}

String _panelName(_Panel panel) => switch (panel) {
  _Panel.project => 'Project',
  _Panel.integrations => 'Integrations',
  _Panel.composer => 'Task',
  _Panel.agents => 'Agents',
  _Panel.board => 'Board',
  _Panel.checks => 'Checks',
  _Panel.git => 'Git',
  _Panel.database => 'Database',
  _Panel.query => 'Query',
};

bool get _useColor =>
    !Platform.environment.containsKey('NO_COLOR') &&
    Platform.environment['TERM'] != 'dumb';

int _cells(int rune) {
  if (rune >= 0x0300 && rune <= 0x036f) return 0;
  final wide =
      rune >= 0x1100 &&
      (rune <= 0x115f ||
          rune >= 0x2e80 && rune <= 0xa4cf ||
          rune >= 0xac00 && rune <= 0xd7a3 ||
          rune >= 0xf900 && rune <= 0xfaff ||
          rune >= 0xff01 && rune <= 0xff60 ||
          rune >= 0x1f300);
  return wide ? 2 : 1;
}

({String text, int cursor}) _inputWindow(_TextInput input, int width) {
  final runes = input.text.runes.toList();
  var start = input.cursor;
  var cursor = 0;
  while (start > 0) {
    final cells = _cells(runes[start - 1]);
    if (cursor + cells >= width) break;
    cursor += cells;
    start--;
  }
  return (text: String.fromCharCodes(runes.skip(start)), cursor: cursor);
}

String _fit(String value, int width) {
  if (width <= 0) return '';
  final safe = value
      .replaceAll(_unsafeTerminalCharacters, ' ')
      .replaceAll('\t', '  ');
  final out = StringBuffer();
  var used = 0;
  for (final rune in safe.runes) {
    final cells = _cells(rune);
    if (used + cells > width) break;
    out.writeCharCode(rune);
    used += cells;
  }
  out.write(' ' * (width - used));
  return out.toString();
}

String _paint(_Line line, int width, [String background = '']) {
  final style = _useColor ? '$_base$background' : '';
  if (line.cells.isEmpty) {
    return '$style${_useColor ? line.tone : ''}${_fit(line.text, width)}';
  }
  final content = StringBuffer();
  var remaining = width;
  for (final cell in line.cells) {
    if (remaining == 0) break;
    final columns = min(remaining, cell.width);
    if (_useColor) content.write('$style${cell.tone}');
    content.write(_fit(cell.text, columns));
    remaining -= columns;
  }
  return '$content$style${' ' * remaining}';
}

List<_Line> _items(
  List<String> items, {
  required int selected,
  required int limit,
  required String empty,
  _Panel? panel,
  void Function(int)? select,
  bool focused = true,
  bool keepSelection = false,
  bool showUnfocusedMarker = true,
  String Function(int)? tone,
  List<_Line> Function(int)? details,
  List<_Line> Function(int)? before,
}) {
  if (limit <= 0) return [];
  if (items.isEmpty) return [_line('  $empty', _muted)];
  final index = selected.clamp(0, items.length - 1);
  final start = min(max(0, index - limit ~/ 2), max(0, items.length - limit));
  return [
    for (var item = start; item < min(items.length, start + limit); item++) ...[
      if (before != null) ...before(item),
      _line(
        '${item != index
            ? '  '
            : focused
            ? '› '
            : keepSelection && showUnfocusedMarker
            ? '• '
            : '  '}${items[item]}',
        '${(focused || keepSelection) && item == index ? _selected : ''}${tone?.call(item) ?? ''}',
        panel,
        select == null ? null : () => select(item),
      ),
      if (details != null) ...details(item),
    ],
  ];
}

extension _WorkspaceScreen on _TerminalWorkspace {
  void _draw() {
    if (_closed.isCompleted) return;
    final terminalWidth = max(1, stdout.terminalColumns - 1);
    final terminalHeight = max(1, stdout.terminalLines);
    final framed = terminalWidth >= 106 && terminalHeight >= 20;
    _frameLeft = framed ? 3 : 0;
    _frameTop = framed ? 1 : 0;
    final width = terminalWidth - 2 * _frameLeft;
    final height = terminalHeight - 2 * _frameTop;
    final footer = height >= 8 ? 2 : 1;
    final body = max(0, height - 2 - footer);
    final wide = width >= 91;
    final leftWidth = wide ? (width ~/ 5).clamp(19, 28) : 0;
    final rightWidth = wide ? (width ~/ 4).clamp(23, 38) : 0;
    final centerWidth = wide ? width - leftWidth - rightWidth - 2 : width;
    final centerLeft = wide ? leftWidth + 2 : 1;
    final rightLeft = width - rightWidth + 1;
    final editor = _panel == _Panel.board ? _project.cardEditor : null;
    final screen = StringBuffer('\x1b[?25l');
    _hits.clear();

    final frameTone = _useColor
        ? '$_base\x1b[48;2;18;26;39m\x1b[38;2;50;67;88m'
        : '';
    var row = 0;
    void terminalRow(int line, String content) {
      screen.write('\x1b[$line;1H$content\x1b[K');
    }

    if (framed) terminalRow(1, '$frameTone  ╭${'─' * width}╮  ');
    void writeRow(String content) {
      if (row >= height) return;
      row++;
      terminalRow(
        row + _frameTop,
        framed ? '$frameTone  │$content$frameTone│  ' : content,
      );
    }

    void showCursor(int line, int column) {
      screen.write('\x1b[${line + _frameTop};${column + _frameLeft}H\x1b[?25h');
    }

    String cell(_Line line, int left, int columns, [String background = '']) {
      if (line.action case final action?) {
        _hit(left, row + 1, columns, 1, line.panel, action);
      }
      for (final link in line.links) {
        _hit(
          left + link.offset,
          row + 1,
          min(link.width, columns - link.offset),
          1,
          _Panel.composer,
          link.open,
        );
      }
      return _paint(line, columns, background);
    }

    const keys = '[^G Keys]';
    final keysWidth = width >= 24 ? keys.length + 2 : 0;
    _hit(
      width - keysWidth + 1,
      1,
      keysWidth,
      1,
      null,
      () => _helpOpen = !_helpOpen,
    );
    writeRow(
      _paint(
        _columns([
          (text: '  H A R P Y', tone: '$_surface$_brand', width: 13),
          (
            text: '  ${_project.name}',
            tone: '$_surface$_bold',
            width: max(0, width - 13 - keysWidth),
          ),
          if (keysWidth > 0) (text: '$keys  ', tone: _button, width: keysWidth),
        ]),
        width,
        _surface,
      ),
    );
    writeRow(_navigation(width, wide: wide));

    if (wide) {
      final centerPanel = _primaryPanel;
      _hit(1, 3, leftWidth, body, _Panel.project, () => _focus(_Panel.project));
      _hit(
        leftWidth + 2,
        3,
        centerWidth,
        body,
        centerPanel,
        () => _focus(centerPanel),
      );
      final left = _navigator(body);
      final center = _primary(centerWidth, body, centerLeft);
      final right = _sidebar(rightWidth, body, rightLeft);
      final gutter = _paint(_line('│', _divider), 1);
      for (var index = 0; index < body; index++) {
        writeRow(
          cell(_at(left, index), 1, leftWidth, _pane) +
              gutter +
              cell(_at(center, index), leftWidth + 2, centerWidth) +
              gutter +
              cell(_at(right, index), rightLeft, rightWidth, _pane),
        );
      }
    } else {
      _hit(1, 3, width, body, _panel, () => _focus(_panel));
      final view = _helpOpen
          ? _hints(expanded: true)
          : _paletteOpen
          ? _palette(width, body)
          : switch (_panel) {
              _Panel.project => _navigator(body),
              _Panel.composer ||
              _Panel.agents ||
              _Panel.board ||
              _Panel.checks ||
              _Panel.query ||
              _Panel.integrations => _primary(width, body, 1),
              _Panel.git || _Panel.database => _inspector(_panel, width, body),
            };
      for (var index = 0; index < body; index++) {
        writeRow(cell(_at(view, index), 1, width));
      }
    }

    writeRow(_paint(_workspaceStatus(width, row + 1), width, _surface));
    if (footer == 2) {
      writeRow(
        _paint(
          _line('  $_notice', _feedbackTone(_notice, fallback: '')),
          width,
        ),
      );
    }
    if (framed) terminalRow(terminalHeight, '$frameTone  ╰${'─' * width}╯  ');
    screen.write('\x1b[0m');
    if (!_paletteOpen && !_helpOpen && body >= 5) {
      if (_panel == _Panel.composer &&
          (_project.previewTitle == null ||
              _project.composer.text.isNotEmpty)) {
        final window = _inputWindow(_project.composer, max(1, centerWidth - 4));
        final column = min(width, centerLeft + 4 + window.cursor);
        showCursor(body + 1, column);
      } else if ((_panel, _databaseInput) case (
        _Panel.query,
        final input?,
      ) when _project.connectionForm?.portCursor == null) {
        final window = _inputWindow(input, max(1, centerWidth - 4));
        final column = min(width, centerLeft + 4 + window.cursor);
        showCursor(4, column);
      } else if (editor != null && body >= _cardFormHeight) {
        final window = _inputWindow(
          editor.input,
          max(1, centerWidth - _cardInputInset),
        );
        final column = min(width, centerLeft + _cardInputInset + window.cursor);
        final line = body - 2 + editor.field.index;
        showCursor(line, column);
      } else {
        screen.write('\x1b[?25l');
      }
    } else {
      screen.write('\x1b[?25l');
    }
    stdout.write(screen.toString());
  }

  String _navigation(int width, {required bool wide}) {
    final groups = {
      'Workspace': [_Panel.project, _Panel.integrations],
      'Work': [_Panel.composer, _Panel.agents, _Panel.board, _Panel.checks],
      'Inspect': [
        _Panel.git,
        _Panel.database,
        if (_databaseInput != null) _Panel.query,
      ],
    };
    String label(_Panel panel) =>
        panel == _Panel.composer && _project.selectedAgent != null
        ? 'Chat'
        : _panelName(panel);
    final cells = <_Cell>[];
    var left = 1;
    void add(String text, String tone, [_Panel? panel]) {
      final size = text.length;
      if (panel != null) {
        _hit(left, 2, size, 1, panel, () => _focus(panel));
      }
      cells.add((text: text, tone: tone, width: size));
      left += size;
    }

    final groupedWidth = groups.entries.fold(
      0,
      (total, group) =>
          total +
          group.key.length +
          4 +
          group.value.fold(0, (size, panel) => size + label(panel).length + 3),
    );
    final plainWidth = _focusOrder.fold(
      0,
      (size, panel) => size + label(panel).length + 3,
    );
    for (final group in groups.entries) {
      if (width >= groupedWidth) {
        add(' ${group.key}  ', _muted);
      } else if (width < plainWidth && !group.value.contains(_panel)) {
        continue;
      }
      final visible = group.value.fold(
        0,
        (size, panel) => size + label(panel).length + 3,
      );
      for (final panel in group.value) {
        if (width < visible && panel != _panel) continue;
        final focused = panel == _panel;
        final open = wide && (panel == _centerPanel || panel == _rightPanel);
        final name = label(panel);
        add(
          focused
              ? '[$name]'
              : open
              ? '‹$name›'
              : ' $name ',
          focused ? '$_primaryAction$_bold' : _button,
          panel,
        );
        add(' ', '');
      }
      if (width >= groupedWidth) add(' ', '');
    }
    return _paint(_columns(cells), width);
  }

  _Line _workspaceStatus(int width, int row) {
    final project = _project;
    final agentIndex = project.selectedAgent;
    final agent = agentIndex == null ? null : _agents[agentIndex];
    final seconds = project.agentClock.elapsed.inSeconds;
    final (activity, tone) = switch ((
      project.agentRunning,
      agent == null ? null : project.turnResult,
    )) {
      (true, _) => (
        '${project.cancelRequested ? 'Stopping' : 'Running'} · ${seconds}s',
        _warning,
      ),
      (false, _TurnResult.finished) => ('Turn finished · ${seconds}s', _added),
      (false, _TurnResult.failed) => ('Turn failed', _removed),
      (false, _TurnResult.cancelled) => ('Turn cancelled', _warning),
      _ => (
        agent == null
            ? 'Draft mode'
            : agent.installed
            ? 'Ready'
            : 'Unavailable',
        _accent,
      ),
    };
    final checks = project.verification == null
        ? _checksOutcome(project)
        : project.checksCancelled
        ? 'stopping'
        : (project.runningCheck?.startsWith('dart test') ?? false)
        ? 'testing'
        : 'analyzing';
    final checkTone = switch (checks) {
      'passed' => _added,
      'failed' => _removed,
      'not run' => _muted,
      _ => _warning,
    };
    final git = project.git;
    final gitLabel = git.available
        ? '${git.branch.split('...').first} · ${git.changes.isEmpty ? 'clean' : '${git.changes.length} changed'}'
        : git.branch;
    final dbCount = project.databases.length;
    final db = dbCount == 0 ? 'No local DB' : '$dbCount local DB';
    final cells = <_Cell>[];
    var left = 1;
    void add(String label, String tone, {void Function()? action}) {
      final text = '  $label  ';
      final size = text.runes.fold(0, (total, rune) => total + _cells(rune));
      if (cells.isNotEmpty && left + size - 1 > width) return;
      if (action != null) _hit(left, row, size, 1, null, action);
      cells.add((text: text, tone: tone, width: size));
      left += size;
    }

    add('${agent?.name ?? 'Local'} · $activity', '$tone$_bold');
    add(
      '[Checks: $checks]',
      '$_button$checkTone',
      action: () => _focus(_Panel.checks),
    );
    if (project.inspectingDatabase) add('DB: inspecting', _warning);
    if (project.developmentSession != null && !project.agentRunning) {
      add(
        '[Candidate]',
        _button,
        action: () => unawaited(_command('/candidate')),
      );
    }
    add(gitLabel, _blue);
    add(db, _muted);
    add('v$version', _muted);
    return _columns(cells);
  }

  List<_Line> _sidebar(int width, int height, int left) {
    final hints = _hints();
    final inspectorHeight = height >= hints.length + 5
        ? height - hints.length - 1
        : height;
    if (inspectorHeight <= 0) return [];
    _hit(
      left,
      3,
      width,
      inspectorHeight,
      _rightPanel,
      () => _focus(_rightPanel),
    );
    final inspector = _inspector(_rightPanel, width, inspectorHeight);
    return [
      ...inspector,
      for (var row = inspector.length; row < inspectorHeight; row++) _line(''),
      if (inspectorHeight < height) ...[_line('─' * width, _divider), ...hints],
    ];
  }

  List<_Line> _hints({bool expanded = false}) {
    final shortcuts = _paletteOpen
        ? ['↑↓  Select command', 'Enter  Run', 'Esc  Close palette']
        : switch (_panel) {
            _Panel.composer when _project.previewTitle != null => [
              '↑↓  Scroll preview',
              if (_project.previewChange != null) 'Ctrl-T  File / diff',
              'Esc  Close preview',
            ],
            _Panel.composer => [
              'Enter  Submit',
              if (_project.composer.text.startsWith('/'))
                'Tab  Complete command'
              else
                '↑↓  Scroll chat',
              if (_project.agentRunning) 'Ctrl-C  Stop the turn',
            ],
            _Panel.project when _projectSection == _ProjectSection.files => [
              'Enter  Open file',
              '←  Parent directory',
              'a  Attach file',
              'i  Integrations',
            ],
            _Panel.project => [
              '↑↓  Select project',
              'Enter  Switch project',
              'i  Integrations',
            ],
            _Panel.integrations => [
              '↑↓  Select integration',
              'Space / Enter  Toggle',
              'Esc  Return to project',
            ],
            _Panel.agents => ['↑↓  Select profile', 'Enter  Apply profile'],
            _Panel.board when _project.cardEditor != null => [
              if (_project.cardEditor?.field == _CardField.spec)
                'Tab  Complete path'
              else
                'Tab  Next field',
              'Enter  Save card',
              'Esc  Cancel editing',
            ],
            _Panel.board => [
              'Enter  Edit card',
              'n  New · r  Run card',
              '[ / ]  Move stage',
            ],
            _Panel.checks when _project.checksLogOpen => [
              '↑↓  Scroll output',
              'Esc  Back to pipeline',
            ],
            _Panel.checks => [
              'Arrows  Select step',
              if (_project.checkResult(_project.checkIndex) != null)
                'Enter  Open log',
              if (_project.verification == null)
                'r  Run checks'
              else if (!_project.checksCancelled)
                's  Stop checks',
            ],
            _Panel.git => ['↑↓  Select change', 'Enter  Open diff'],
            _Panel.database => [
              '↑↓  Select database or object',
              'Enter  Open',
              if (_databaseInput != null) 'Tab  Query',
            ],
            _Panel.query when _project.connectionForm != null => [
              if (_project.connectionForm?.ports?.isNotEmpty ?? false)
                '↓  Select container · Enter  Open'
              else
                'Enter  Connect',
              if (_project.connectionForm?.engine == 'sqlite')
                'Tab  Complete path'
              else
                'Ctrl-L  Find Docker ports',
              'Esc  Close connection helper',
            ],
            _Panel.query => [
              'Enter  Run read-only query',
              'Tab Complete · ↑↓ Rows',
              'PgUp/PgDn Pages · Ctrl-←→ Cols',
            ],
          };
    return [
      _line('  KEYBOARD SHORTCUTS', '$_surface$_bold'),
      for (var index = 0; index < 3; index++)
        _line(index < shortcuts.length ? '  ${shortcuts[index]}' : '', _blue),
      _line('  [^P Commands]', _button, null, _openPalette),
      _line('  Tab Views · ^D Quit', _muted),
      if (expanded) ...[
        _line('  WORKSPACE', '$_surface$_bold'),
        _line('  Ctrl-O  Workspaces · Ctrl-F  Find a file', _blue),
        _line('  Tab  Complete commands and paths', _blue),
        _line('  Ctrl-T  Switch between file and diff', _blue),
        _line('  Ctrl-R  Refresh', _blue),
        _line('  [Esc Close]', _button, null, () => _helpOpen = false),
      ],
    ];
  }

  void _hit(
    int left,
    int top,
    int width,
    int height,
    _Panel? panel,
    void Function() action,
  ) {
    if (width <= 0 || height <= 0) return;
    _hits.add((
      top: top + _frameTop,
      bottom: top + _frameTop + height - 1,
      left: left + _frameLeft,
      right: left + _frameLeft + width - 1,
      panel: panel,
      action: action,
    ));
  }

  _Panel get _primaryPanel => _centerPanel;

  List<_Line> _primary(int width, int height, int left) {
    if (_helpOpen) return _hints(expanded: true);
    if (_paletteOpen) return _palette(width, height);
    return switch (_primaryPanel) {
      _Panel.integrations => _integrationView(width, height),
      _Panel.agents => _agentList(height),
      _Panel.board => _boardView(width, height, left),
      _Panel.checks => _checksView(width, height, left),
      _Panel.query => _databaseScreen(width, height),
      _ => _center(width, height, left),
    };
  }

  List<_Line> _checksView(int width, int height, int left) {
    final project = _project;
    if (project.checksLogOpen) return _checkLog(width, height, left);

    final running = project.verification != null;
    final stopping = running && project.checksCancelled;
    final outcome = _checksOutcome(project);
    final status = running ? (stopping ? 'Stopping' : 'Running') : outcome;
    final tone = running
        ? (stopping ? _warning : _blue)
        : _feedbackTone(outcome);
    final commit = project.checkCandidateCommit;
    final pipeline = commit == null
        ? 'Local pipeline'
        : 'Candidate · ${commit.substring(0, 12)}';
    return [
      _title('CHECKS · ${project.name}', _Panel.checks),
      _line('  $pipeline  ·  $status', '$tone$_bold'),
      _buttons(width, left, 5, _Panel.checks, [
        (
          running ? (stopping ? 'Stopping…' : 'Stop') : 'Run local checks',
          stopping ? null : _activateChecks,
        ),
        if (project.checkResult(project.checkIndex) != null)
          ('Open log', () => _openCheckLog(project.checkIndex)),
      ], primary: !running),
      _line(''),
      ..._checksGraph(width, height, left),
    ];
  }

  List<_Line> _checksGraph(int width, int height, int left) {
    final project = _project;
    final count = localCheckArguments.length;
    final columns = width >= 2 + count * 22 + (count - 1) * 5;
    final boxed = columns || height >= 4 + count * 4 + count - 1;
    final cardWidth = min(22, max(1, width - 2));
    const firstRow = 7;
    final cards = <List<_Cell>>[];
    for (final (index, arguments) in localCheckArguments.indexed) {
      final command = 'dart ${arguments.first}';
      final (icon, label, tone) = _checkStyle(project.checkState(index));
      final selected = project.checkIndex == index;
      final fill = selected ? _selected : _pane;
      final title = '${selected ? '›' : ' '} $command';
      final status = '$icon $label';
      final inner = cardWidth - 2;
      final card = boxed && inner > 0
          ? [
              (text: '┌${'─' * inner}┐', tone: tone, width: cardWidth),
              (
                text: '│${_fit(title, inner)}│',
                tone: '$fill$_bold',
                width: cardWidth,
              ),
              (
                text: '│${_fit('  $status', inner)}│',
                tone: '$fill$tone',
                width: cardWidth,
              ),
              (text: '└${'─' * inner}┘', tone: tone, width: cardWidth),
            ]
          : [
              (
                text: '$title  ·  $status',
                tone: '$fill$tone',
                width: max(1, width - 2),
              ),
            ];
      final top = columns ? firstRow : firstRow + index * (card.length + 1);
      final column = columns ? left + 2 + index * (cardWidth + 5) : left + 2;
      _hit(
        column,
        top,
        card.first.width,
        card.length,
        _Panel.checks,
        () => _openCheckLog(index),
      );
      cards.add(card);
    }

    const inset = (text: '', tone: '', width: 2);
    if (columns) {
      return [
        for (var row = 0; row < cards.first.length; row++)
          _columns([
            inset,
            for (final (index, card) in cards.indexed) ...[
              if (index > 0)
                (text: row == 1 ? ' ──▶ ' : '', tone: _divider, width: 5),
              card[row],
            ],
          ]),
      ];
    }
    return [
      for (final (index, card) in cards.indexed) ...[
        if (index > 0) _line('${' ' * (2 + cardWidth ~/ 2)}↓', _divider),
        for (final row in card) _columns([inset, row]),
      ],
    ];
  }

  List<_Line> _checkLog(int width, int height, int left) {
    final project = _project;
    final result = project.checkResult(project.checkIndex)!;
    final (icon, label, tone) = _checkStyle(
      project.checkState(project.checkIndex),
    );
    final rows = <_Line>[
      for (final raw in const LineSplitter().convert(result.output))
        ..._checkLogRows(raw, width),
    ];
    final available = max(0, height - 4);
    project.checksOffset = project.checksOffset.clamp(
      0,
      max(0, rows.length - available),
    );
    return [
      _title('LOG · ${result.command}', _Panel.checks),
      _line('  $icon $label  ·  Exit ${result.exitCode}', '$tone$_bold'),
      _buttons(width, left, 5, _Panel.checks, [
        (
          'Back to pipeline',
          () {
            _focus(_Panel.checks);
            project.checksLogOpen = false;
          },
        ),
      ]),
      _line(''),
      if (rows.isEmpty) _line('  No output', _muted),
      ...rows.skip(project.checksOffset).take(available),
    ];
  }

  List<_Line> _palette(int width, int height) {
    final commands = _filteredCommands;
    final rows = <_Line>[];
    String? group;
    var selectedRow = 0;
    final labelWidth = width >= 56 ? min(30, width ~/ 2) : width;
    for (final (index, command) in commands.indexed) {
      if (group != command.group) {
        group = command.group;
        rows.add(_line('  ${group.toUpperCase()}', '$_surface$_accent$_bold'));
      }
      final selected = index == _paletteCursor;
      if (selected) selectedRow = rows.length;
      final marker = selected ? '› ' : '  ';
      final base = selected ? _selected : '';
      void activate() => _runPaletteCommand(command);
      final description = command.description;
      final sameRow = width - labelWidth >= 18;
      if (sameRow) {
        for (final (lineIndex, line) in _wrap(
          description,
          width - labelWidth,
        ).indexed) {
          rows.add((
            text: '',
            tone: '',
            links: const [],
            cells: [
              (
                text: lineIndex == 0 ? '$marker${command.syntax}' : '',
                tone: '$base$_blue$_bold',
                width: labelWidth,
              ),
              (text: line, tone: '$base$_inputHint', width: width - labelWidth),
            ],
            panel: null,
            action: activate,
          ));
        }
      } else {
        rows.add(
          _line(
            '$marker${command.syntax}',
            '$base$_blue$_bold',
            null,
            activate,
          ),
        );
        for (final line in _wrap(description, max(1, width - 4))) {
          rows.add(_line('    $line', '$base$_inputHint', null, activate));
        }
      }
    }
    final limit = max(0, height - 3);
    final start = min(
      max(0, selectedRow - limit ~/ 2),
      max(0, rows.length - limit),
    );
    return [
      _line('  COMMAND PALETTE', '$_surface$_accent$_bold'),
      _inputLine(
        '  / Search commands: ',
        _paletteQuery,
        _paletteQuery.isEmpty ? 'type to filter' : '',
        width,
        _selected,
        null,
        null,
      ),
      if (rows.isEmpty)
        _line('  No matching commands', _inputHint)
      else
        ...rows.skip(start).take(limit),
      _line('  ↑↓ Move · Enter/Click · Esc Close', '$_surface$_inputHint'),
    ];
  }

  List<_Line> _agentList(int height) => [
    _title('AGENTS', _Panel.agents),
    _line('  Choose a development agent or stay in Local mode', _muted),
    ..._items(
      [
        if (_project.selectedAgent == null)
          'Local  ·  No agent  [Selected]'
        else
          'Local  ·  No agent',
        ..._agents.indexed.map((entry) {
          final (index, agent) = entry;
          final availability = agent.installed
              ? 'Available'
              : 'Not found on PATH';
          final selection = index == _project.selectedAgent
              ? '  [Selected]'
              : '';
          return '${agent.name}  ·  $availability$selection';
        }),
      ],
      selected: _project.agentCursor,
      limit: height - 3,
      empty: 'No local agents found',
      tone: (index) => index == 0
          ? _accent
          : (_agents[index - 1].installed ? _added : _muted),
      panel: _Panel.agents,
      select: _chooseAgent,
    ),
  ];

  List<_Line> _boardView(int width, int height, int left) {
    final tasks = _orderedTasks;
    final selected = _selectedTask;
    final editor = _project.cardEditor;
    if (editor != null && height < _cardFormHeight) {
      return [_line('  Resize to edit the card', _warning)];
    }
    final toolbar = editor == null
        ? _buttons(width, left, 5, _Panel.board, [
            ('+ New', () => _editCard(null)),
            ('Edit', selected == null ? null : () => _editCard(selected)),
            ('Run', selected == null ? null : () => unawaited(_runTask())),
            (
              'Move left',
              selected == null || selected.stage == TaskStage.backlog
                  ? null
                  : () => _moveTask(-1),
            ),
            (
              'Move right',
              selected == null || selected.stage == TaskStage.done
                  ? null
                  : () => _moveTask(1),
            ),
          ])
        : _line('');
    final details = editor != null
        ? _cardForm(editor, width, height, left)
        : [
            if (selected != null) ...[
              _line('  #${selected.id}  ${selected.title}', '$_surface$_bold'),
              if (selected.description.isNotEmpty)
                _line('  ${selected.description}'),
              _line('  Spec file: ${selected.spec ?? 'None linked'}', _muted),
              if (selected.outcome != null) _line('  ${selected.outcome}'),
            ],
          ];
    final listHeight = max(0, height - details.length);
    final rows = <_Line>[
      _title('TASK BOARD · ${tasks.length} TASKS', _Panel.board),
      _line('  ${_project.name} · Local board', _muted),
      toolbar,
    ].take(listHeight).toList();

    void select(WorkspaceTask task) {
      _focus(_Panel.board);
      _project.taskCursor = task.id;
    }

    if (tasks.isEmpty && rows.length < listHeight && editor == null) {
      rows.add(_line('  Press n to add a task.', _muted));
    } else if (width < 62) {
      rows.addAll(
        _items(
          [
            for (final task in tasks)
              '${task.stage.label} · #${task.id} ${task.title}',
          ],
          selected: tasks.indexWhere((task) => task.id == selected?.id),
          limit: listHeight - rows.length,
          empty: 'No cards',
          tone: (index) => _stageTone(tasks[index].stage),
          panel: _Panel.board,
          select: editor == null ? (index) => select(tasks[index]) : null,
        ),
      );
    } else if (tasks.isNotEmpty && rows.length < listHeight) {
      final columns = [
        for (final stage in TaskStage.values)
          tasks.where((task) => task.stage == stage).toList(),
      ];
      final columnWidth = (width - 2) ~/ columns.length;
      rows.add(
        _columns([
          (text: '', tone: '', width: 2),
          for (final stage in TaskStage.values)
            (
              text: '${stage.label}  ${columns[stage.index].length}',
              tone: '$_surface${_stageTone(stage)}$_bold',
              width: columnWidth,
            ),
        ]),
      );
      final available = listHeight - rows.length;
      final longest = columns.map((column) => column.length).reduce(max);
      final selectedLine = selected == null
          ? -1
          : columns[selected.stage.index].indexWhere(
              (task) => task.id == selected.id,
            );
      final offset = max<int>(0, selectedLine - max<int>(0, available - 1));
      for (var row = offset; row < min(longest, offset + available); row++) {
        final cells = <_Cell>[(text: '', tone: '', width: 2)];
        for (final (column, entries) in columns.indexed) {
          if (row >= entries.length) {
            cells.add((text: '', tone: '', width: columnWidth));
            continue;
          }
          final task = entries[row];
          final focused = task.id == selected?.id;
          cells.add((
            text: '${focused ? '›' : ' '} #${task.id} ${task.title}',
            tone: '${focused ? _selected : ''}${_stageTone(task.stage)}',
            width: columnWidth,
          ));
          if (editor == null) {
            _hit(
              left + 2 + column * columnWidth,
              rows.length + 3,
              columnWidth,
              1,
              _Panel.board,
              () => select(task),
            );
          }
        }
        rows.add(_columns(cells));
      }
    }
    return [
      ...rows,
      for (var i = rows.length; i < listHeight; i++) _line(''),
      ...details,
    ];
  }

  List<_Line> _cardForm(_CardEditor editor, int width, int height, int left) {
    _Line input(_CardField field) {
      final value = editor.value(field);
      final active = editor.field == field && _panel == _Panel.board;
      final window = active
          ? _inputWindow(value, max(1, width - _cardInputInset)).text
          : value.text;
      final marker = active ? '›' : ' ';
      final placeholder = switch (field) {
        _CardField.title => 'Task title',
        _CardField.description => 'Optional details',
        _CardField.spec => 'Optional Markdown path',
      };
      final hint = value.text.isEmpty
          ? placeholder
          : active &&
                field == _CardField.spec &&
                value.cursor == value.text.runes.length
          ? _completionHint(value.text, _specChoices(value.text))
          : '';
      return _inputLine(
        '  ${field.label.padRight(_cardInputInset - 4)}$marker ',
        window,
        hint,
        width,
        active ? _selected : _pane,
        _Panel.board,
        () {
          _focus(_Panel.board);
          editor.focus(field);
        },
      );
    }

    final task = editor.task;
    return [
      _title(
        task == null
            ? 'NEW CARD'
            : 'EDIT CARD #${task.id} · ${task.stage.label}',
        _Panel.board,
      ),
      for (final field in _CardField.values) input(field),
      _line(
        '  ${editor.error ?? (editor.field == _CardField.spec ? 'Optional .md path · Tab completes' : 'Only the title is required.')}',
        editor.error == null ? _muted : _removed,
      ),
      _buttons(width, left, height + 2, _Panel.board, [
        ('Save', () => _saveCard(editor)),
        (
          'Cancel',
          () {
            _project.cardEditor = null;
            _focus(_Panel.board);
          },
        ),
      ], primary: true),
    ];
  }

  _Line _buttons(
    int width,
    int left,
    int row,
    _Panel panel,
    List<(String, void Function()?)> actions, {
    bool primary = false,
  }) {
    final cells = <_Cell>[(text: '', tone: '', width: 2)];
    var column = left + 2;
    for (final (index, (label, action)) in actions.indexed) {
      final text = action == null ? '($label)' : '[$label]';
      if (column + text.length > left + width) break;
      if (action != null) _hit(column, row, text.length, 1, panel, action);
      cells
        ..add((
          text: text,
          tone: action == null
              ? _muted
              : primary && index == 0
              ? _primaryAction
              : _button,
          width: text.length,
        ))
        ..add((text: '', tone: '', width: 1));
      column += text.length + 1;
    }
    return _columns(cells);
  }

  _Line _at(List<_Line> lines, int index) =>
      index < lines.length ? lines[index] : _line('');

  _Line _title(String name, _Panel panel) => _line(
    '${_panel == panel ? '▸ ' : '  '}$name',
    _panel == panel ? '$_surface$_accent$_bold' : '$_surface$_bold',
    panel,
    () => _focus(panel),
  );

  int _projectListHeight(int height) =>
      min(max(2, height ~/ 3), projects.length + 1);

  bool _projectFocused(_ProjectSection section) =>
      _panel == _Panel.project && _projectSection == section;

  _Line _projectTitle(String name, _ProjectSection section) => _line(
    '${_projectFocused(section) ? '▸ ' : '  '}$name',
    _projectFocused(section) ? '$_surface$_accent$_bold' : '$_surface$_bold',
    _Panel.project,
    () => _focusProject(section),
  );

  List<_Line> _navigator(int height) {
    if (height < 6) {
      return _projectSection == _ProjectSection.workspaces
          ? _projects(height)
          : _files(height);
    }
    final projectHeight = _projectListHeight(height);
    return [
      ..._projects(projectHeight),
      _line('─' * 28, _divider),
      ..._files(height - projectHeight - 1),
    ];
  }

  List<_Line> _projects(int height) => [
    _projectTitle('WORKSPACES', _ProjectSection.workspaces),
    ..._items(
      [
        for (final (index, project) in projects.indexed)
          '${index == _projectIndex ? '• ' : '  '}${project.name}',
      ],
      selected: _projectFocused(_ProjectSection.workspaces)
          ? _projectCursor
          : _projectIndex,
      focused: _projectFocused(_ProjectSection.workspaces),
      limit: height - 1,
      empty: 'No projects',
      tone: (index) => index == _projectIndex ? _accent : '',
      panel: _Panel.project,
      select: _select,
    ),
  ];

  List<_Line> _files(int height) {
    final project = _project;
    return [
      _projectTitle('PROJECT FILES', _ProjectSection.files),
      _line('  ${project.query ?? project.directory}', _muted),
      ..._items(
        [
          for (final file in project.files)
            if (project.query == null)
              '${path.basename(file.path)}${file.directory ? '/' : ''}'
            else
              file.path,
        ],
        selected: project.fileIndex,
        focused: _projectFocused(_ProjectSection.files),
        keepSelection: true,
        limit: height - 2,
        empty: 'No files',
        tone: (index) => _fileTone(project.files[index]),
        panel: _Panel.project,
        select: (index) {
          _focusProject(_ProjectSection.files);
          _project.fileIndex = index;
          unawaited(_activate());
        },
      ),
    ];
  }

  List<_Line> _inspector(_Panel panel, int width, int height) {
    final project = _project;
    if (panel == _Panel.database) {
      final view = project.databaseView;
      final object = view?.object;
      final objectIndex = object == null
          ? -1
          : _databaseObjectStart + view!.schema.objects.indexOf(object);
      final details = <_Line>[];
      if (view != null &&
          view.schemaExpanded &&
          object != null &&
          (objectIndex - project.databaseIndex).abs() < max(1, height ~/ 3)) {
        final columns = view.columns[object];
        final room = min(7, max(0, height ~/ 2 - 1));
        if (room > 0) {
          if (columns == null || columns.isEmpty) {
            details.add(
              _line(
                view.schemaError != null
                    ? '        Schema unavailable'
                    : columns == null
                    ? '        Loading schema…'
                    : '        No columns',
                view.schemaError == null ? _muted : _removed,
              ),
            );
          } else {
            final count = min(columns.length, room);
            final start = view.schemaOffset.clamp(
              0,
              max(0, columns.length - count + 1),
            );
            final more = columns.length > room;
            for (final column
                in columns.skip(start.toInt()).take(more ? count - 1 : count)) {
              details.add(
                _line('        ${column.name}  ${column.type}', _muted),
              );
            }
            if (more) {
              details.add(
                _line(
                  '        PgUp/PgDn · ${start + 1}/${columns.length}',
                  _muted,
                ),
              );
            }
          }
        }
      }
      final entries = _databaseEntries;
      final actions = _TerminalWorkspace._databaseActions.length;
      final objectStart = _databaseObjectStart;
      final hasSources = entries.length > actions;
      for (var index = objectStart; index < entries.length; index++) {
        final marker = index == objectIndex && view!.schemaExpanded
            ? '⌄ '
            : '  ';
        entries[index] = '$marker${entries[index]}';
      }
      return [
        _title('DATABASE', _Panel.database),
        _line(switch (project.databaseView) {
          final view? =>
            '  ${workspaceDatabaseEngines[view.connection.engine]} · read-only',
          null => '  Connections · read-only',
        }, _muted),
        ..._items(
          entries,
          selected: project.databaseIndex,
          limit: height - (hasSources ? 3 : 2) - details.length,
          before: (index) => index == actions
              ? [_line('  ${'─' * max(0, width - 4)}', _divider)]
              : const [],
          details: (index) => index == objectIndex ? details : const [],
          focused: _panel == _Panel.database,
          keepSelection: true,
          showUnfocusedMarker: false,
          empty: 'No databases',
          tone: (index) => index < actions
              ? _accent
              : index < objectStart
              ? '$_blue$_bold'
              : _blue,
          panel: _Panel.database,
          select: (index) {
            _focus(_Panel.database);
            _project.databaseIndex = index;
            unawaited(_activate());
          },
        ),
      ];
    }
    return [
      _title('GIT   ·   ${project.git.changes.length} CHANGED', _Panel.git),
      _line('  ${project.git.branch}', project.git.available ? _blue : _muted),
      ..._items(
        [
          for (final change in project.git.changes)
            '${change.status} ${change.path}',
        ],
        selected: project.changeIndex,
        limit: height - 2,
        focused: _panel == _Panel.git,
        keepSelection: true,
        empty: project.git.available
            ? 'Working tree clean'
            : 'Status unavailable',
        tone: (index) => _gitTone(project.git.changes[index].status),
        panel: _Panel.git,
        select: (index) {
          _focus(_Panel.git);
          _project.changeIndex = index;
          unawaited(_activate());
        },
      ),
    ];
  }

  List<_Line> _databaseScreen(int width, int height) {
    final form = _project.connectionForm;
    final view = _project.databaseView;
    final input = _databaseInput;
    if (input == null || height < 4) return [];
    final window = _inputWindow(input, max(1, width - 4));
    final engine = form?.engine ?? view!.connection.engine;
    final label = workspaceDatabaseEngines[engine];
    final container = form != null && engine != 'sqlite';
    final placeholder = form != null
        ? (container ? 'Environment variable name' : 'SQLite path on this host')
        : switch (engine) {
            'mongo' => 'Select a collection and edit its JSON filter',
            'redis' => 'GET key',
            _ => 'SELECT * FROM a table in the navigator',
          };
    final String hint;
    if (input.text.isEmpty) {
      hint = placeholder;
    } else if (input.cursor == input.text.runes.length &&
        form?.portCursor == null) {
      if (form?.engine == 'sqlite') {
        hint = _completionHint(input.text, _fileChoices(input.text));
      } else if (form == null &&
          view != null &&
          workspaceDatabaseUsesSql(view.connection)) {
        final (:start, :choices) = _databaseQueryChoices(view);
        hint = _completionHint(
          String.fromCharCodes(input.text.runes.skip(start)),
          choices,
        );
      } else {
        hint = '';
      }
    } else {
      hint = '';
    }
    final ready =
        (input.text.trim().isNotEmpty ||
            (form?.endpoint != null && form!.canConnectWithoutUri)) &&
        !_project.inspectingDatabase &&
        !(view?.running ?? false);
    final lines = [
      _title(
        form != null ? 'CONNECT · $label' : 'QUERY · $label · read-only',
        _Panel.query,
      ),
      _inputLine(
        '  › ',
        window.text,
        hint,
        width,
        _panel == _Panel.query && form?.portCursor == null
            ? _selected
            : _surface,
        _Panel.query,
        () {
          form?.portCursor = null;
          _focus(_Panel.query);
        },
      ),
      _line(
        form != null ? '  [Connect]' : '  [Run query]',
        ready ? _primaryAction : _muted,
        _Panel.query,
        ready
            ? () {
                _focus(_Panel.query);
                if (form == null) {
                  unawaited(_activate());
                } else {
                  unawaited(_submitConnectionForm(form));
                }
              }
            : null,
      ),
      _line('─' * width, _divider),
    ];
    if (form != null) {
      final endpoint = form.endpoint;
      final ports = form.ports;
      lines.addAll([
        if (endpoint != null)
          _line(
            '  Docker · ${endpoint.container} · ${workspaceDatabasePortLabel(endpoint)}',
            _accent,
          ),
        if (!container) ...[
          _line('  Enter a path to an existing SQLite file.'),
          _line('  In Docker, use the host path of a bind-mounted file.'),
        ] else ...[
          if (endpoint != null && !form.canConnectWithoutUri)
            _line('  Enter the variable with the user and database URI.'),
          if (endpoint != null && form.canConnectWithoutUri)
            _line(
              '  Use a URI variable for credentials, TLS or another database.',
            ),
          if (endpoint == null && ports == null && !form.finding)
            _line('  Enter a URI variable name or choose a container.'),
          _line(
            form.finding
                ? '  Finding published ports…'
                : '  [Find Docker ports]  Ctrl-L',
            form.finding ? _muted : _button,
            _Panel.query,
            form.finding ? null : () => unawaited(_findContainerPorts(form)),
          ),
          if (form.portError case final error?)
            for (final part in _wrap(error, max(1, width - 4)))
              _line('  $part', _removed),
        ],
      ]);
      if (ports != null) {
        lines.addAll(
          _items(
            [
              for (final port in ports)
                '${port.container}  ${workspaceDatabasePortLabel(port)}',
            ],
            selected: form.portCursor ?? 0,
            focused: _panel == _Panel.query && form.portCursor != null,
            limit: height - lines.length,
            empty: 'No published ports found for this engine.',
            tone: (_) => _blue,
            panel: _Panel.query,
            select: (index) {
              _focus(_Panel.query);
              unawaited(_chooseContainerPort(form, ports[index]));
            },
          ),
        );
      }
      return lines.take(height).toList();
    }
    final opened = view!;
    final result = opened.result;
    final object = opened.object;
    final objectLabel =
        object != null &&
            (engine == 'mongo' ||
                input.text ==
                    workspaceDatabaseObjectQuery(opened.connection, object))
        ? ' · ${workspaceDatabaseObjectName(object)}'
        : '';
    lines.add(_line('  RESULTS$objectLabel', '$_surface$_bold'));
    if (opened.running) {
      lines.add(_line('  Running query…', _warning));
    } else if (opened.error case final error?) {
      for (final text in _wrap(error, max(1, width - 4))) {
        lines.add(_line('  $text', _removed));
      }
    } else if (result == null) {
      lines.add(
        _line('  Select an object in Database to preview rows.', _muted),
      );
      if (opened.schema.objects.isEmpty) {
        lines.add(_line('  No visible objects found.', _muted));
      }
      for (final detail in opened.schema.details) {
        lines.add(_line('  $detail', _muted));
      }
    } else if (result.rows.isEmpty) {
      lines.add(_line('  No rows matched.', _muted));
    } else {
      final remaining = max(0, height - lines.length - 2);
      final widths = <int>[];
      var available = width - 2;
      for (
        var index = opened.firstColumn;
        index < result.columns.length && available > 0;
        index++
      ) {
        int measure(String text) =>
            text.runes.take(30).fold(0, (size, rune) => size + _cells(rune));
        var cell = measure(result.columns[index]);
        for (final row in result.rows) {
          cell = max(cell, measure(_databaseCell(row[index])));
        }
        final preferred = (cell + 2).clamp(7, 32);
        if (widths.isNotEmpty && preferred > available) break;
        final size = min(preferred, available);
        widths.add(size);
        available -= size;
      }
      final columns = result.columns
          .skip(opened.firstColumn)
          .take(widths.length)
          .toList();
      _Line row(List<Object?> values, String tone) => _columns([
        (text: '  ', tone: tone, width: 2),
        for (final (index, value) in values.indexed)
          (text: _databaseCell(value), tone: tone, width: widths[index]),
      ]);
      final offset = opened.offset.clamp(
        0,
        max(0, result.rows.length - remaining),
      );
      lines
        ..add(
          _line(
            '  Page ${opened.page + 1} · ${result.rows.length} ${result.rows.length == 1 ? 'row' : 'rows'}'
            '${result.hasMore ? ' · PgDn next' : ''}${opened.page > 0 ? ' · PgUp back' : ''}'
            ' · cols ${opened.firstColumn + 1}–${opened.firstColumn + columns.length}/${result.columns.length}',
            _muted,
          ),
        )
        ..add(row(columns, '$_surface$_blue'));
      for (final (index, values)
          in result.rows.skip(offset.toInt()).take(remaining).indexed) {
        lines.add(
          row(
            values.skip(opened.firstColumn).take(columns.length).toList(),
            index.isEven ? '' : _surface,
          ),
        );
      }
    }
    return lines.take(height).toList();
  }

  String _databaseCell(Object? value) => switch (value) {
    null => 'NULL',
    final List<int> bytes => utf8.decode(
      bytes.take(256).toList(),
      allowMalformed: true,
    ),
    _ => value.toString(),
  };

  List<_Line> _center(int width, int height, int left) {
    if (height < 5) {
      return [_line('  Resize terminal · Ctrl-D to quit', _warning)];
    }
    final project = _project;
    final preview = project.previewTitle;
    final agent = project.selectedAgent == null
        ? null
        : _agents[project.selectedAgent!];
    final bodyHeight = height - 2;
    final content = <_Line>[];
    if (preview != null) {
      if (project.previewWidth != width) {
        project
          ..previewWidth = width
          ..previewRows = _renderPreview(
            project.preview,
            project.previewFormat,
            width,
          );
      }
      final available = bodyHeight - 1;
      project.previewOffset = project.previewOffset.clamp(
        0,
        max(0, project.previewRows.length - available),
      );
      content
        ..add(_title('PREVIEW · $preview', _Panel.composer))
        ..addAll(
          project.previewRows.skip(project.previewOffset).take(available),
        );
    } else if (agent != null && project.conversation.isNotEmpty) {
      final lines = <_Line>[];
      final links = _chatLinks(project);
      for (final message in project.conversation) {
        final (speaker, tone, background) = switch (message.role) {
          _ChatRole.user => ('You', _accent, _pane),
          _ChatRole.agent => (agent.name, _blue, ''),
          _ChatRole.system => ('System', _feedbackTone(message.text), ''),
        };
        if (lines.isNotEmpty) lines.add(_line(''));
        if (message.role == _ChatRole.system) {
          lines.add(_line('  $speaker', '$tone$_bold'));
          for (final part in const LineSplitter().convert(message.text)) {
            for (final line in _wrap(part, max(1, width - 4))) {
              lines.add(_line('    $line'));
            }
          }
          continue;
        }
        final label = '$speaker · ';
        if (message.markdown case final nodes?) {
          lines.addAll(
            _markdownRows(
              nodes,
              width,
              speaker: _previewCell(label, '$tone$_bold'),
              link: (target) {
                final link = _chatLink(
                  target,
                  message.directory ?? project.root,
                );
                if (link == null) return null;
                final number = links[link];
                if (number == null) return null;
                return (
                  number: number,
                  open: () => unawaited(_openChatLink(project, link)),
                );
              },
            ),
          );
          continue;
        }
        final limit = max(1, width - 4);
        final parts = const LineSplitter().convert(message.text);
        for (final (index, part) in parts.indexed) {
          final inset = index == 0 ? label.length : 0;
          final wrapped = _wrap(part, max(1, limit - inset)).toList();
          if (index == 0) {
            lines.add(
              _columns([
                (
                  text: '  $label',
                  tone: '$background$tone$_bold',
                  width: label.length + 2,
                ),
                (
                  text: wrapped.first,
                  tone: background,
                  width: max(0, width - label.length - 2),
                ),
              ]),
            );
          }
          for (final line in wrapped.skip(index == 0 ? 1 : 0)) {
            lines.add(_line('    $line', background));
          }
        }
      }
      final room = bodyHeight - (project.agentRunning ? 2 : 1);
      project.conversationScroll = project.conversationScroll.clamp(
        0,
        max(0, lines.length - room),
      );
      final end = lines.length - project.conversationScroll;
      final scrollLabel = project.conversationScroll == 0
          ? ''
          : ' · ${project.conversationScroll} lines below';
      content
        ..add(
          _title(
            'AGENT CHAT${links.isEmpty ? '' : ' · /links'}$scrollLabel',
            _Panel.composer,
          ),
        )
        ..addAll(lines.sublist(max(0, end - room), end));
      if (project.agentRunning) {
        const frames = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];
        final elapsed = project.agentClock.elapsed;
        final frame = _useColor
            ? frames[(elapsed.inMilliseconds ~/ 180) % frames.length]
            : '…';
        final activity = project.cancelRequested
            ? 'Stopping'
            : project.agentActivity;
        content.add(
          _line(
            '  $frame $activity · ${elapsed.inSeconds}s',
            '$_surface$_warning',
          ),
        );
      }
    } else if (project.draft.isNotEmpty) {
      content.addAll([
        _title('LOCAL TASK DRAFT', _Panel.composer),
        _line(''),
        for (final line in _wrap(project.draft, max(1, width - 4)))
          _line('  $line'),
        _line(''),
        _line('  /draft to edit · /add to create a card', _muted),
      ]);
    } else {
      content.add(
        _title(
          agent == null ? 'LOCAL TASK DRAFT' : 'AGENT CHAT',
          _Panel.composer,
        ),
      );
      final art = startupMark(
        columns: min(width, 44),
        rows: min(bodyHeight, 17),
      );
      if (art != 'HARPY') {
        final lines = art.split('\n');
        final artWidth = lines.map((line) => line.length).reduce(max);
        final padding = ' ' * max(0, (width - artWidth) ~/ 2);
        content.addAll(lines.map((line) => _line('$padding$line', _accent)));
      }
      content.addAll([
        _line(''),
        _line(
          agent == null
              ? '  Capture a task for the board'
              : '  Start a conversation with ${agent.name}',
          _bold,
        ),
        _line(''),
        _line(
          agent == null
              ? '  Write a draft below, or open Agents to start a chat.'
              : '  Ask a question or describe a change.',
        ),
        _line(
          agent == null
              ? '  /verify runs the local analyzer and tests.'
              : '  The agent works in a separate candidate workspace.',
          _muted,
        ),
      ]);
    }

    final shown = content.take(bodyHeight).toList();
    final window = _inputWindow(project.composer, max(1, width - 4));
    final placeholder = agent == null ? 'Draft a task' : 'Send a task';
    return [
      ...shown,
      for (var i = shown.length; i < bodyHeight; i++) _line(''),
      _inputLine(
        '  › ',
        window.text,
        project.composer.text.isEmpty
            ? placeholder
            : _panel == _Panel.composer &&
                  project.composer.cursor ==
                      project.composer.text.runes.length &&
                  project.composer.text.startsWith('/')
            ? _completionHint(
                project.composer.text,
                _commandChoices(project.composer.text),
              )
            : '',
        width,
        _panel == _Panel.composer ? _selected : _surface,
        _Panel.composer,
        () => _focus(_Panel.composer),
      ),
      _composerActions(width, height + 2, left, agent),
    ];
  }

  _Line _composerActions(int width, int row, int left, WorkspaceAgent? agent) {
    final project = _project;
    final command = project.composer.text.trimLeft().startsWith('/');
    final canSubmit =
        project.composer.text.trim().isNotEmpty &&
        (command || !project.agentRunning);
    final submit = command
        ? 'Run command'
        : agent == null
        ? 'Save draft'
        : 'Send';
    final cells = <_Cell>[(text: '', tone: '', width: 2)];
    var column = left + 2;
    void button(String label, void Function()? action, {bool primary = false}) {
      final text = action == null ? '($label)' : '[$label]';
      if (column + text.length > left + width) return;
      if (action != null) {
        _hit(column, row, text.length, 1, _Panel.composer, action);
      }
      cells.add((
        text: '$text  ',
        tone: action == null
            ? _muted
            : primary
            ? _primaryAction
            : _button,
        width: text.length + 2,
      ));
      column += text.length + 2;
    }

    if (project.agentRunning) {
      button('Stop', () => _stopAgent(project));
    }
    if (project.previewTitle != null) {
      button('Close preview', () {
        _clearPreview();
        _focus(_Panel.composer);
      });
    }
    if (project.previewChange case final change?) {
      button(
        project.previewIsDiff ? 'Preview file' : 'Show diff',
        () => unawaited(
          _openGitChange(project, change, diff: !project.previewIsDiff),
        ),
      );
    }
    button(
      submit,
      canSubmit
          ? () {
              _focus(_Panel.composer);
              unawaited(_activate());
            }
          : null,
      primary: true,
    );
    button('Agents', () => _focus(_Panel.agents));
    final context = [
      if (command)
        'Tab completes'
      else
        'Skill ${project.selectedSkill ?? 'Auto'}',
      if (project.attachments.isNotEmpty)
        'Context: ${project.attachments.join(", ")}',
    ].join(' · ');
    cells.add((
      text: context,
      tone: _muted,
      width: max(0, left + width - column),
    ));
    return _columns(cells);
  }
}

Iterable<String> _wrap(String text, int width) sync* {
  final safe = text
      .replaceAll(_unsafeTerminalCharacters, ' ')
      .replaceAll('\t', '  ');
  var line = StringBuffer();
  var used = 0;
  for (final match in RegExp(r'\s+|\S+').allMatches(safe)) {
    final word = match.group(0)!;
    final wordWidth = word.runes.fold(0, (total, rune) => total + _cells(rune));
    if (word.startsWith(' ') && used + wordWidth >= width && used != 0) {
      continue;
    }
    if (used != 0 && used + wordWidth > width) {
      yield line.toString().trimRight();
      line = StringBuffer();
      used = 0;
    }
    for (final rune in word.runes) {
      final size = _cells(rune);
      if (used != 0 && used + size > width) {
        yield line.toString();
        line = StringBuffer();
        used = 0;
      }
      line.writeCharCode(rune);
      used += size;
    }
  }
  yield line.toString().trimRight();
}
