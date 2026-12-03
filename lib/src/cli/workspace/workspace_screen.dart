part of 'terminal_workspace.dart';

typedef _Line = ({
  String text,
  String tone,
  _Panel? panel,
  void Function()? action,
});
typedef _Command = ({String label, void Function() run});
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
const _muted = '\x1b[38;2;148;163;183m';
const _accent = '\x1b[38;2;111;224;195m';
const _warning = '\x1b[38;2;241;188;113m';
const _added = '\x1b[38;2;129;211;149m';
const _removed = '\x1b[38;2;251;150;155m';
const _selected = '\x1b[48;2;37;58;71m\x1b[38;2;226;245;240m';

final _unsafeTerminalCharacters =
    RegExp(r'[\x00-\x08\x0a-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');

_Line _line(
  String text, [
  String tone = '',
  _Panel? panel,
  void Function()? action,
]) =>
    (text: text, tone: tone, panel: panel, action: action);

String _panelName(_Panel panel) => switch (panel) {
      _Panel.project => 'Project',
      _Panel.composer => 'Task',
      _Panel.agents => 'Agents',
      _Panel.board => 'Board',
      _Panel.git => 'Git',
      _Panel.database => 'Database',
    };

bool get _useColor =>
    !Platform.environment.containsKey('NO_COLOR') &&
    Platform.environment['TERM'] != 'dumb';

int _cells(int rune) {
  if (rune >= 0x0300 && rune <= 0x036f) return 0;
  final wide = rune >= 0x1100 &&
      (rune <= 0x115f ||
          rune >= 0x2e80 && rune <= 0xa4cf ||
          rune >= 0xac00 && rune <= 0xd7a3 ||
          rune >= 0xf900 && rune <= 0xfaff ||
          rune >= 0xff01 && rune <= 0xff60 ||
          rune >= 0x1f300);
  return wide ? 2 : 1;
}

({String text, int cursor}) _inputWindow(_Project project, int width) {
  final runes = project.input.runes.toList();
  var start = project.cursor;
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
  final safe =
      value.replaceAll(_unsafeTerminalCharacters, ' ').replaceAll('\t', '  ');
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

String _paint(_Line line, int width, [String background = '']) => _useColor
    ? '$_base$background${line.tone}${_fit(line.text, width)}'
    : _fit(line.text, width);

List<_Line> _items(
  List<String> items, {
  required int selected,
  required int limit,
  required String empty,
  _Panel? panel,
  void Function(int)? select,
  bool focused = true,
}) {
  if (limit <= 0) return [];
  if (items.isEmpty) return [_line('  $empty', _muted)];
  final index = selected.clamp(0, items.length - 1);
  final start = min(max(0, index - limit ~/ 2), max(0, items.length - limit));
  return [
    for (var item = start; item < min(items.length, start + limit); item++)
      _line(
        '${focused && item == index ? '› ' : '  '}${items[item]}',
        focused && item == index ? _selected : '',
        panel,
        select == null ? null : () => select(item),
      ),
  ];
}

extension _WorkspaceScreen on _TerminalWorkspace {
  void _draw() {
    if (_closed.isCompleted) return;
    final width = max(1, stdout.terminalColumns - 1);
    final height = max(1, stdout.terminalLines);
    final body = max(0, height - 5);
    final wide = width >= 91;
    final leftWidth = wide ? (width ~/ 5).clamp(19, 28) : 0;
    final rightWidth = wide ? (width ~/ 4).clamp(23, 38) : 0;
    final centerWidth = wide ? width - leftWidth - rightWidth - 2 : width;
    final screen = StringBuffer();
    _hits.clear();

    var row = 0;
    void writeRow(String content) {
      if (row >= height) return;
      row++;
      screen.write('\x1b[$row;1H$content\x1b[K');
    }

    String cell(_Line line, int left, int columns, [String background = '']) {
      if (line.action case final action?) {
        _hit(left, row + 1, columns, 1, line.panel, action);
      }
      return _paint(line, columns, background);
    }

    final git = _project.git;
    writeRow(_paint(
      _line('  H A R P Y   /   ${_project.name}   /   ${git.branch}',
          '$_surface$_accent'),
      width,
    ));
    var tabStart = 3;
    final tabs = StringBuffer(_paint(_line(''), 2));
    for (final panel in _Panel.values) {
      if (tabStart > width) break;
      final label =
          panel == _panel ? '[${_panelName(panel)}]' : _panelName(panel);
      final length = min(label.length + 2, width - tabStart + 1);
      _hit(tabStart, 2, length, 1, panel, () => _focus(panel));
      tabs.write(_paint(
        _line('$label  ', panel == _panel ? _selected : _muted),
        length,
      ));
      tabStart += length;
    }
    tabs.write(_paint(_line(''), max(0, width - tabStart + 1)));
    writeRow(tabs.toString());

    if (wide) {
      final centerPanel = _primaryPanel;
      _hit(1, 3, leftWidth, body, _Panel.project, () => _focus(_Panel.project));
      _hit(leftWidth + 2, 3, centerWidth, body, centerPanel,
          () => _focus(centerPanel));
      _hit(width - rightWidth + 1, 3, rightWidth, body, _rightPanel,
          () => _focus(_rightPanel));
      final left = _navigator(body);
      final center = _primary(centerWidth, body, leftWidth + 2);
      final right = _inspector(_rightPanel, body);
      final gutter = _paint(_line(''), 1);
      for (var index = 0; index < body; index++) {
        writeRow(
          cell(_at(left, index), 1, leftWidth, _pane) +
              gutter +
              cell(_at(center, index), leftWidth + 2, centerWidth) +
              gutter +
              cell(
                  _at(right, index), width - rightWidth + 1, rightWidth, _pane),
        );
      }
    } else {
      _hit(1, 3, width, body, _panel, () => _focus(_panel));
      final view = _paletteOpen
          ? _palette(body)
          : switch (_panel) {
              _Panel.project => _navigator(body),
              _Panel.composer ||
              _Panel.agents ||
              _Panel.board =>
                _primary(width, body, 1),
              _Panel.git || _Panel.database => _inspector(_panel, body),
            };
      for (var index = 0; index < body; index++) {
        writeRow(cell(_at(view, index), 1, width));
      }
    }

    writeRow(_paint(_line('  $_notice', _muted), width));
    final database = _project.databases.isEmpty
        ? 'No local DB'
        : '${_project.databases.length} local DB';
    final branch = git.branch.split('...').first;
    final agent = _project.selectedAgent;
    final activeAgent = agent == null ? 'Local' : _agents[agent].name;
    writeRow(_paint(
        _line(
          '  v$version  ·  Local  ·  ${path.basename(path.dirname(_project.root))}/${_project.name}  ·  $branch  ·  '
              '${git.changes.length} changes  ·  $database  ·  $activeAgent',
          '$_surface$_accent',
        ),
        width));
    writeRow(_paint(
        _line(
          '  Click or Tab · Panels   ↑↓ Navigate   ^P Commands   ^O Projects   ^F Find   ^D Quit',
          _muted,
        ),
        width));
    screen.write('\x1b[0m');
    if (_panel == _Panel.composer && !_paletteOpen && height >= 10) {
      final start = wide ? leftWidth + 2 : 1;
      final window = _inputWindow(_project, max(1, centerWidth - 4));
      final cursor = min(width, start + 4 + window.cursor);
      screen.write('\x1b[${height - 4};${cursor}H\x1b[?25h');
    } else {
      screen.write('\x1b[?25l');
    }
    stdout.write(screen.toString());
  }

  void _hit(int left, int top, int width, int height, _Panel? panel,
      void Function() action) {
    if (width <= 0 || height <= 0) return;
    _hits.add((
      top: top,
      bottom: top + height - 1,
      left: left,
      right: left + width - 1,
      panel: panel,
      action: action,
    ));
  }

  _Panel get _primaryPanel => _centerPanel;

  List<_Line> _primary(int width, int height, int left) {
    if (_paletteOpen) return _palette(height);
    return switch (_primaryPanel) {
      _Panel.agents => _agentList(height),
      _Panel.board => _boardView(width, height, left),
      _ => _center(width, height),
    };
  }

  List<_Line> _palette(int height) => [
        _line('  COMMAND PALETTE', '$_surface$_accent'),
        _line(
            '  > Search commands: ${_paletteQuery.isEmpty ? 'type to filter' : _paletteQuery}',
            _selected),
        ..._items(
          _filteredCommands.map((command) => command.label).toList(),
          selected: _paletteCursor,
          limit: height - 3,
          empty: 'No matching commands',
          select: (index) {
            final command = _filteredCommands[index];
            _paletteOpen = false;
            command.run();
          },
        ),
        _line('  Enter Run   Esc Close', _muted),
      ];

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
              final availability =
                  agent.installed ? 'Available' : 'Not found on PATH';
              final selection =
                  index == _project.selectedAgent ? '  [Selected]' : '';
              return '${agent.name}  ·  $availability$selection';
            }),
          ],
          selected: _project.agentCursor,
          limit: height - 3,
          empty: 'No local agents found',
          panel: _Panel.agents,
          select: _chooseAgent,
        ),
      ];

  List<_Line> _boardView(int width, int height, int left) {
    final tasks = _orderedTasks;
    final selected = _selectedTask;
    _hit(left + 2, 5, 10, 1, _Panel.board, () => _prepare('/add '));
    _hit(left + 14, 5, 10, 1, _Panel.board, () => _moveTask(-1));
    _hit(left + 26, 5, 11, 1, _Panel.board, () => _moveTask(1));
    final header = [
      _title('TASK BOARD   ·   ${tasks.length} TASKS', _Panel.board),
      _line('  ${_project.name} · Local board', _muted),
      _line('  + New task    Move left   Move right', _accent),
    ];
    if (tasks.isEmpty) {
      return [...header, _line(''), _line('  Press n to add a task.', _muted)];
    }
    if (width < 62) {
      return [
        ...header,
        ..._items(
          [
            for (final task in tasks)
              '${task.stage.label} · #${task.id} ${task.title}'
          ],
          selected: tasks.indexWhere((task) => task.id == selected?.id),
          limit: height - 4,
          empty: 'No tasks',
          panel: _Panel.board,
          select: (index) => _project.taskCursor = tasks[index].id,
        ),
        _line('  n Add   [ ] Move', _muted),
      ];
    }

    final columns = [
      for (final stage in TaskStage.values)
        tasks.where((task) => task.stage == stage).toList(),
    ];
    final columnWidth = (width - 2) ~/ columns.length;
    final rows = <_Line>[
      ...header,
      _line(''),
      _line(
          '  ${TaskStage.values.map((stage) {
            final count = columns[stage.index].length;
            return _fit('${stage.label}  $count', columnWidth);
          }).join()}',
          _accent),
    ];
    final available = max(0, height - 7);
    final longest = columns.map((column) => column.length).reduce(max);
    final selectedLine = selected == null
        ? -1
        : columns[selected.stage.index]
            .indexWhere((task) => task.id == selected.id);
    final offset = max<int>(0, selectedLine - max<int>(0, available - 1));
    for (var row = offset; row < min(longest, offset + available); row++) {
      final value = StringBuffer('  ');
      for (final (column, entries) in columns.indexed) {
        if (row >= entries.length) {
          value.write(' ' * columnWidth);
          continue;
        }
        final task = entries[row];
        final marker = task.id == selected?.id ? '›' : ' ';
        value.write(_fit('$marker #${task.id} ${task.title}', columnWidth));
        _hit(left + 2 + column * columnWidth, rows.length + 3, columnWidth, 1,
            _Panel.board, () {
          _focus(_Panel.board);
          _project.taskCursor = task.id;
        });
      }
      rows.add(_line(value.toString()));
    }
    return [
      ...rows,
      if (selected != null)
        _line('  #${selected.id} · ${selected.title}', _muted),
      _line('  n Add   [ ] Move', _muted),
    ];
  }

  _Line _at(List<_Line> lines, int index) =>
      index < lines.length ? lines[index] : _line('');

  _Line _title(String name, _Panel panel) => _line(
      '  $name',
      _panel == panel ? '$_surface$_accent' : _surface,
      panel,
      () => _focus(panel));

  int _projectListHeight(int height) =>
      min(max(2, height ~/ 3), projects.length + 1);

  bool _projectFocused(_ProjectSection section) =>
      _panel == _Panel.project && _projectSection == section;

  _Line _projectTitle(String name, _ProjectSection section) => _line(
        '  $name',
        _projectFocused(section) ? '$_surface$_accent' : _surface,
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
      _line(''),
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
        limit: height - 2,
        empty: 'No files',
        panel: _Panel.project,
        select: (index) {
          _focusProject(_ProjectSection.files);
          _project.fileIndex = index;
          unawaited(_activate());
        },
      ),
    ];
  }

  List<_Line> _inspector(_Panel panel, int height) {
    final project = _project;
    if (panel == _Panel.database) {
      return [
        _title('DATABASE', _Panel.database),
        _line('  Schema · read-only', _muted),
        ..._items(
          _databaseEntries,
          selected: project.databaseIndex,
          limit: height - 2,
          empty: 'No databases',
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
      _line('  ${project.git.branch}', _muted),
      ..._items(
        [
          for (final change in project.git.changes)
            '${change.status} ${change.path}',
        ],
        selected: project.changeIndex,
        limit: height - 2,
        empty:
            project.git.available ? 'Working tree clean' : 'Status unavailable',
        panel: _Panel.git,
        select: (index) {
          _focus(_Panel.git);
          _project.changeIndex = index;
          unawaited(_activate());
        },
      ),
    ];
  }

  List<_Line> _center(int width, int height) {
    if (height < 5) {
      return [_line('  Resize terminal · Ctrl-Q to quit', _warning)];
    }
    final project = _project;
    final bodyHeight = height - 2;
    final content = <_Line>[];
    if (project.previewTitle case final title?) {
      content
        ..add(_line('  $title', '$_surface$_accent'))
        ..addAll(project.preview
            .skip(project.previewOffset)
            .take(bodyHeight - 1)
            .map((line) => _line(
                  '  $line',
                  line.startsWith('+')
                      ? _added
                      : (line.startsWith('-') ? _removed : ''),
                )));
    } else if (project.selectedAgent != null &&
        project.conversation.isNotEmpty) {
      final conversation = [
        for (final line in project.conversation)
          if (line.isEmpty) '' else ..._wrap(line, max(1, width - 4)),
      ];
      final end = max(0, conversation.length - project.conversationScroll);
      content.add(_line(
        project.agentRunning
            ? '  AGENT SESSION   ·   RUNNING'
            : '  AGENT SESSION',
        _accent,
      ));
      final waiting = project.awaitingReply;
      final room = bodyHeight - (waiting ? 2 : 1);
      for (final line in conversation.sublist(max(0, end - room), end)) {
        content.add(_line('  $line', line.startsWith('You ·') ? _accent : ''));
      }
      if (waiting) {
        const frames = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];
        final elapsed = project.agentClock.elapsed;
        final frame = frames[(elapsed.inMilliseconds ~/ 120) % frames.length];
        final label =
            project.cancelRequested ? 'Stopping' : 'Waiting for reply';
        content.add(_line('  $frame $label · ${elapsed.inSeconds}s', _muted));
      }
    } else if (project.draft.isNotEmpty) {
      content.addAll([
        _line('  LOCAL TASK DRAFT', _accent),
        _line(''),
        for (final line in _wrap(project.draft, max(1, width - 4)))
          _line('  $line'),
        _line(''),
        _line('  Draft · /draft to edit', _muted),
      ]);
    } else {
      final art = startupMark(columns: width, rows: bodyHeight + 1);
      final lines = art.split('\n');
      final artWidth = lines.map((line) => line.length).reduce(max);
      final padding = ' ' * max(0, (width - artWidth) ~/ 2);
      final lead = max(0, (bodyHeight - lines.length - 1) ~/ 2);
      content.addAll([
        for (var i = 0; i < lead; i++) _line(''),
        for (final line in lines) _line('$padding$line', _accent),
      ]);
    }

    final shown = content.take(bodyHeight).toList();
    final window = _inputWindow(project, max(1, width - 4));
    return [
      ...shown,
      for (var i = shown.length; i < bodyHeight; i++) _line(''),
      _line(
        '  › ${project.input.isEmpty ? (project.selectedAgent == null ? 'Draft a task or type /help' : 'Send a task or type /help') : window.text}',
        _panel == _Panel.composer ? _selected : _surface,
      ),
      _line(
        project.attachments.isEmpty
            ? (project.selectedAgent == null
                ? '    Local mode · Choose an agent in Agents'
                : '    ${_agents[project.selectedAgent!].name} · /candidate · /stop')
            : '    Context: ${project.attachments.join(", ")}',
        _muted,
        _Panel.agents,
        project.attachments.isEmpty ? () => _focus(_Panel.agents) : null,
      ),
    ];
  }
}

Iterable<String> _wrap(String text, int width) sync* {
  var line = '';
  for (final word in text.split(RegExp(r'\s+'))) {
    if (line.isNotEmpty && line.length + 1 + word.length > width) {
      yield line;
      line = '';
    }
    line = line.isEmpty ? word : '$line $word';
  }
  if (line.isNotEmpty) yield line;
}
