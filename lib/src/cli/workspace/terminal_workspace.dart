import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:harpy/src/cli/startup_mark.dart';
import 'package:harpy/src/cli/workspace/agent_session.dart';
import 'package:harpy/src/cli/workspace/local_verification.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:harpy/src/cli/workspace/workspace_database.dart';
import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:harpy/src/cli/workspace/workspace_tasks.dart';
import 'package:path/path.dart' as path;

part 'workspace_screen.dart';

/// Opens Harpy's interactive workspace in the current terminal.
Future<void> runTerminalWorkspace({
  required String root,
  required String version,
}) async {
  await _TerminalWorkspace(await workspaceRoot(root), version).run();
}

enum _Panel { project, composer, agents, board, git, database }

enum _ProjectSection { workspaces, files }

class _Project {
  _Project(this.root)
      : files = workspaceFiles(root, '.'),
        board = WorkspaceBoard(root),
        settings = WorkspaceSettings(root);

  final String root;
  String get name => path.basename(root);

  String directory = '.';
  String? query;
  List<WorkspaceFile> files;
  List<WorkspaceFile> databases = [];
  final connections = <WorkspaceDatabase>[];
  bool inspectingDatabase = false;
  String rightPanel = 'git';
  WorkspaceGit git = (branch: 'Git loading', changes: [], available: false);
  int fileIndex = 0;
  int changeIndex = 0;
  int databaseIndex = 0;
  int previewOffset = 0;
  final WorkspaceBoard board;
  final WorkspaceSettings settings;
  List<WorkspaceTask> tasks = [];
  int taskCursor = 0;
  int agentCursor = 0;
  int? selectedAgent;
  DevelopmentSession? developmentSession;
  bool agentRunning = false;
  bool awaitingReply = false;
  final agentClock = Stopwatch();
  bool cancelRequested = false;
  final conversation = <String>[];
  int conversationScroll = 0;
  LocalVerification? verification;
  List<LocalCheck>? checks;
  String input = '';
  int cursor = 0;
  String draft = '';
  final attachments = <String>[];
  String? previewTitle;
  List<String> preview = [];
}

class _TerminalWorkspace {
  _TerminalWorkspace(String root, this.version) {
    final resolved = Directory(root).resolveSymbolicLinksSync();
    final initial = _loadProject(resolved);
    projects.add(initial);
    _restoreRightPanel();
    try {
      final saved = initial.settings.read()['projects'];
      if (saved is List<Object?>) {
        for (final directory in saved.whereType<String>()) {
          if (directory != resolved && Directory(directory).existsSync()) {
            _register(directory);
            _registeredProjects.add(directory);
          }
        }
      }
    } on FormatException {
      _notice = 'Unable to read workspace settings';
    } on FileSystemException {
      _notice = 'Unable to read workspace settings';
    }
  }

  final String version;
  final projects = <_Project>[];
  final _registeredProjects = <String>{};
  List<WorkspaceAgent> _agents = workspaceAgents();
  final _hits = <_Hit>[];
  var _paletteOpen = false;
  var _paletteQuery = '';
  var _paletteCursor = 0;
  final _closed = Completer<void>();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  var _projectIndex = 0;
  var _projectCursor = 0;
  var _panel = _Panel.composer;
  var _centerPanel = _Panel.composer;
  var _projectSection = _ProjectSection.files;
  var _rightPanel = _Panel.git;
  static const _databaseActions = ['Open SQLite file…', 'Connect PostgreSQL…'];
  var _notice = 'Local mode · /verify runs checks';
  var _keys = '';
  var _pasting = false;
  Timer? _escapeTimer;
  Timer? _activityTimer;

  _Project get _project => projects[_projectIndex];

  _Project _loadProject(String root) {
    final project = _Project(root);
    try {
      final settings = project.settings.read();
      final agent = _agents.indexWhere(
        (agent) => agent.executable == settings['agent'],
      );
      if (agent >= 0) {
        project
          ..selectedAgent = agent
          ..agentCursor = agent + 1;
        if (projects.isEmpty) {
          _notice = _agents[agent].installed
              ? 'Restored ${_agents[agent].name} for this workspace'
              : '${_agents[agent].name} is unavailable. Choose Local or another agent.';
        }
      }
      if (settings['inspector'] == 'database') project.rightPanel = 'database';
      final connections = settings['connections'];
      if (connections is List<Object?>) {
        for (final entry in connections.whereType<Map<String, Object?>>()) {
          final engine = entry['engine'];
          final source = entry['source'];
          if (engine is String && source is String) {
            final connection = workspaceDatabase(engine, source);
            if (connection != null) project.connections.add(connection);
          }
        }
      }
    } on FormatException {
      _notice = 'Unable to read workspace settings';
    } on FileSystemException {
      _notice = 'Unable to read workspace settings';
    }
    return project;
  }

  void _saveSetting(_Project project, String key, Object? value) {
    try {
      project.settings.write(key, value);
    } on FormatException {
      _notice = 'Unable to save workspace settings';
    } on FileSystemException {
      _notice = 'Unable to save workspace settings';
    }
  }

  void _restoreRightPanel() {
    _rightPanel =
        _project.rightPanel == 'database' ? _Panel.database : _Panel.git;
  }

  List<String> get _databaseEntries => [
        ..._databaseActions,
        for (final connection in _project.connections)
          if (connection.engine == 'sqlite')
            'SQLite · ${path.basename(connection.source)}'
          else
            'PostgreSQL · ${connection.source}',
        for (final file in _project.databases) file.path,
      ];

  Future<void> run() async {
    final echo = stdin.echoMode;
    final lineMode = stdin.lineMode;
    try {
      stdin
        ..lineMode = false
        ..echoMode = false;
      stdout.write(
        '\x1b[?1049h\x1b[?7l\x1b[?2004h\x1b[?1000h\x1b[?1006h\x1b[?25l\x1b[2J',
      );

      if (!Platform.isWindows) {
        _subscriptions
            .add(ProcessSignal.sigwinch.watch().listen((_) => _draw()));
        for (final signal in [
          ProcessSignal.sigint,
          ProcessSignal.sigterm,
          ProcessSignal.sighup,
        ]) {
          _subscriptions.add(signal.watch().listen((_) {
            if (signal == ProcessSignal.sigint && _project.agentRunning) {
              _stopAgent(_project);
              _draw();
            } else {
              _exit();
            }
          }));
        }
      }
      _subscriptions.add(
        stdin
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen(_readKeys, onDone: _exit, onError: _closed.completeError),
      );
      _draw();
      unawaited(_refresh(_project));
      await _closed.future;
    } finally {
      _escapeTimer?.cancel();
      _activityTimer?.cancel();
      stdout.write(
        '\x1b[0m\x1b[?25h\x1b[?1006l\x1b[?1000l\x1b[?2004l\x1b[?7h\x1b[?1049l',
      );
      stdin
        ..echoMode = echo
        ..lineMode = lineMode;
      for (final subscription in _subscriptions) {
        await subscription.cancel();
      }
    }
  }

  void _exit() {
    if (_closed.isCompleted) return;
    for (final project in projects) {
      project.verification?.cancel();
      project.cancelRequested = true;
      project.developmentSession?.cancel();
    }
    _closed.complete();
  }

  Future<void> _refresh(_Project project) async {
    project.files = project.query == null
        ? workspaceFiles(project.root, project.directory)
        : findWorkspaceFiles(project.root, project.query!);
    project.databases = workspaceDatabases(project.root);
    try {
      project.tasks = project.board.read();
    } on Object {
      if (identical(project, _project)) {
        _notice = 'Unable to load the local board';
      }
    }
    _agents = workspaceAgents();
    project.git = await workspaceGit(project.root);
    if (identical(project, _project)) {
      if (_notice == 'Refreshing workspace') _notice = 'Workspace refreshed';
      _draw();
    }
  }

  void _readKeys(String data) {
    _escapeTimer?.cancel();
    _keys += data;
    while (_keys.isNotEmpty && !_closed.isCompleted) {
      if (_keys.startsWith('\x1b[<')) {
        final mouse =
            RegExp(r'^\x1b\[<(\d+);(\d+);(\d+)([Mm])').firstMatch(_keys);
        if (mouse == null) {
          if (_keys.length < 32) break;
          _keys = '';
          break;
        }
        _keys = _keys.substring(mouse.end);
        if (!_pasting && mouse.group(4) == 'M') {
          _mouse(int.parse(mouse.group(1)!), int.parse(mouse.group(2)!),
              int.parse(mouse.group(3)!));
        }
        continue;
      }
      if (_keys.startsWith('\x1b[')) {
        final match = RegExp(r'^\x1b\[[0-9;?]*[A-Za-z~]').firstMatch(_keys);
        if (match == null) {
          if (_keys.length < 24) break;
          _keys = '';
          break;
        }
        final sequence = match.group(0)!;
        _keys = _keys.substring(sequence.length);
        if (sequence == '\x1b[200~' || sequence == '\x1b[201~') {
          _pasting = sequence == '\x1b[200~';
        } else if (!_pasting) {
          _key(sequence);
        }
        continue;
      }

      final rune = _keys.runes.first;
      final key = String.fromCharCode(rune);
      _keys = _keys.substring(key.length);
      if (key == '\x1b' && _keys.isEmpty) {
        _keys = key;
        _escapeTimer = Timer(const Duration(milliseconds: 40), () {
          _keys = '';
          _key('\x1b');
          _draw();
        });
        break;
      }
      if (_pasting) {
        if (_panel == _Panel.composer && (rune >= 32 || key == '\n')) {
          _append(key == '\n' ? ' ' : key);
        }
      } else {
        _key(key);
      }
    }
    _draw();
  }

  void _key(String key) {
    if (_paletteOpen && key != '\x03' && key != '\x04' && key != '\x11') {
      _paletteKey(key);
      return;
    }
    switch (key) {
      case '\x03':
        if (_project.agentRunning) {
          _stopAgent(_project);
        } else {
          _exit();
        }
        return;
      case '\x11':
      case '\x04':
        _exit();
        return;
      case '\t':
      case '\x1b[Z':
        final step = key == '\t' ? 1 : -1;
        _focus(_Panel.values[(_panel.index + step) % _Panel.values.length]);
        return;
      case '\x10':
        _paletteOpen = true;
        _paletteQuery = '';
        _paletteCursor = 0;
        return;
      case '\x0f':
        _focusProject(_ProjectSection.workspaces);
        return;
      case '\x06':
        _prepare('/find ');
        return;
      case '\x12':
        _notice = 'Refreshing workspace';
        unawaited(_refresh(_project));
        return;
      case '\x1b':
        _clearPreview();
        _focus(_Panel.composer);
        return;
      case '\x1b[A':
      case '\x1b[B':
        _move(key == '\x1b[A' ? -1 : 1);
        return;
      case '\x1b[5~':
      case '\x1b[6~':
        _move(key == '\x1b[5~' ? -10 : 10);
        return;
      case '\x1b[D':
      case '\x1b[C':
        if (_panel == _Panel.composer) {
          final delta = key == '\x1b[D' ? -1 : 1;
          _project.cursor =
              (_project.cursor + delta).clamp(0, _project.input.runes.length);
        } else if (key == '\x1b[D') {
          if (_panel == _Panel.project &&
              _projectSection == _ProjectSection.files) {
            _parentDirectory();
          }
        } else {
          unawaited(_activate());
        }
        return;
      case '\r':
      case '\n':
        unawaited(_activate());
        return;
    }

    if (_panel == _Panel.composer) {
      final project = _project;
      if (key == '\x7f' || key == '\b') {
        if (project.cursor > 0) {
          final runes = project.input.runes.toList()
            ..removeAt(project.cursor - 1);
          project
            ..input = String.fromCharCodes(runes)
            ..cursor = project.cursor - 1;
        }
      } else if (key == '\x15') {
        project
          ..input = ''
          ..cursor = 0;
      } else if (key == '\x01' || key == '\x1b[H' || key == '\x1b[1~') {
        project.cursor = 0;
      } else if (key == '\x05' || key == '\x1b[F' || key == '\x1b[4~') {
        project.cursor = project.input.runes.length;
      } else if (key.runes.first >= 32 && !key.startsWith('\x1b')) {
        _append(key);
      }
    } else if ((_panel == _Panel.project &&
            _projectSection == _ProjectSection.files) &&
        key == 'a') {
      _attachFile();
    } else if (_panel == _Panel.board) {
      switch (key) {
        case 'n':
          _prepare('/add ');
        case '[':
          _moveTask(-1);
        case ']':
          _moveTask(1);
      }
    }
  }

  void _append(String input) {
    final project = _project;
    if (project.input.length >= 2000) return;
    final runes = project.input.runes.toList()
      ..insertAll(project.cursor, input.runes);
    project
      ..input = String.fromCharCodes(runes)
      ..cursor += input.runes.length;
  }

  void _focus(_Panel panel) {
    _panel = panel;
    _paletteOpen = false;
    if (panel == _Panel.composer ||
        panel == _Panel.agents ||
        panel == _Panel.board) {
      _centerPanel = panel;
    }
    if ((panel == _Panel.git || panel == _Panel.database) &&
        _rightPanel != panel) {
      _rightPanel = panel;
      _project.rightPanel = panel.name;
      _saveSetting(_project, 'inspector', panel.name);
    }
  }

  void _focusProject(_ProjectSection section) {
    if (section == _ProjectSection.workspaces &&
        (_panel != _Panel.project || _projectSection != section)) {
      _projectCursor = _projectIndex;
    }
    _projectSection = section;
    _focus(_Panel.project);
  }

  void _move(int delta) {
    int move(int index, int length) =>
        (index + delta).clamp(0, max(0, length - 1));
    switch (_panel) {
      case _Panel.project:
        if (_projectSection == _ProjectSection.workspaces) {
          if (delta > 0 &&
              _projectCursor == projects.length - 1 &&
              _project.files.isNotEmpty) {
            _focusProject(_ProjectSection.files);
            _project.fileIndex = 0;
          } else {
            _projectCursor = move(_projectCursor, projects.length);
          }
        } else if (delta < 0 && _project.fileIndex == 0) {
          _focusProject(_ProjectSection.workspaces);
          _projectCursor = projects.length - 1;
        } else {
          _project.fileIndex = move(_project.fileIndex, _project.files.length);
        }
      case _Panel.git:
        _project.changeIndex =
            move(_project.changeIndex, _project.git.changes.length);
      case _Panel.database:
        _project.databaseIndex =
            move(_project.databaseIndex, _databaseEntries.length);
      case _Panel.agents:
        _project.agentCursor = move(_project.agentCursor, _agents.length + 1);
      case _Panel.board:
        final tasks = _orderedTasks;
        final selected =
            tasks.indexWhere((task) => task.id == _project.taskCursor);
        if (tasks.isNotEmpty) {
          _project.taskCursor = tasks[move(max(0, selected), tasks.length)].id;
        }
      case _Panel.composer:
        final project = _project;
        if (project.previewTitle != null) {
          project.previewOffset =
              move(project.previewOffset, project.preview.length);
        } else {
          project.conversationScroll = (project.conversationScroll - delta)
              .clamp(0, project.conversation.length);
        }
    }
  }

  Future<void> _activate() async {
    final project = _project;
    switch (_panel) {
      case _Panel.project:
        if (_projectSection == _ProjectSection.workspaces) {
          _select(_projectCursor);
          return;
        }
        if (project.files.isEmpty) return;
        final file =
            project.files[project.fileIndex.clamp(0, project.files.length - 1)];
        if (file.directory) {
          _browse(file.path);
        } else {
          _show(file.path, workspaceFilePreview(project.root, file.path));
        }
      case _Panel.git:
        if (project.git.changes.isEmpty) return;
        final change = project.git.changes[
            project.changeIndex.clamp(0, project.git.changes.length - 1)];
        final diff = await workspaceDiff(project.root, change);
        if (!_closed.isCompleted && identical(project, _project)) {
          _show('Diff · ${change.path}', diff);
        }
      case _Panel.database:
        final index =
            project.databaseIndex.clamp(0, _databaseEntries.length - 1);
        if (index < _databaseActions.length) {
          if (index == 0) {
            _notice = 'Enter the path to an existing SQLite file.';
            _prepare('/connect sqlite ');
          } else {
            _notice =
                'Enter the name of the variable that holds the PostgreSQL URI.';
            _prepare('/connect postgres ');
          }
        } else if (index <
            _databaseActions.length + project.connections.length) {
          await _inspectDatabase(
            project,
            project.connections[index - _databaseActions.length],
          );
        } else {
          final entry = project.databases[
              index - _databaseActions.length - project.connections.length];
          _show(entry.path, workspaceDatabasePreview(project.root, entry.path));
        }
      case _Panel.agents:
        _chooseAgent(project.agentCursor);
      case _Panel.board:
        final task = _selectedTask;
        if (task == null) {
          _prepare('/add ');
        } else {
          _notice = '#${task.id} · ${task.stage.label} · ${task.title}';
        }
      case _Panel.composer:
        final input = project.input.trim();
        if (input.isEmpty) return;
        project
          ..input = ''
          ..cursor = 0;
        if (input.startsWith('/')) {
          await _command(input);
        } else if (project.selectedAgent != null) {
          unawaited(_sendToAgent(project, input));
        } else {
          project.draft = input;
          _clearPreview();
          _notice = 'Task draft saved locally';
        }
    }
    _draw();
  }

  void _browse(String directory) {
    _project
      ..directory = directory
      ..query = null
      ..fileIndex = 0
      ..files = workspaceFiles(_project.root, directory);
  }

  void _parentDirectory() {
    if (_project.query != null) {
      _browse(_project.directory);
    } else if (_project.directory != '.') {
      _browse(path.dirname(_project.directory));
    }
  }

  void _attachFile() {
    if (_project.files.isEmpty) return;
    final entry =
        _project.files[_project.fileIndex.clamp(0, _project.files.length - 1)];
    if (!entry.directory && !_project.attachments.contains(entry.path)) {
      _project.attachments.add(entry.path);
      _notice = 'Attached locally: ${entry.path}';
    }
  }

  Future<void> _command(String input) async {
    final separator = input.indexOf(' ');
    final command = separator < 0 ? input : input.substring(0, separator);
    final value = separator < 0 ? '' : input.substring(separator + 1).trim();
    switch (command) {
      case '/project':
        if (value.isEmpty) {
          _focusProject(_ProjectSection.workspaces);
          return;
        }
        try {
          final project = _project;
          final root = await workspaceRoot(path.join(project.root, value));
          if (!_closed.isCompleted && identical(project, _project)) {
            _select(_register(root));
            if (root != projects.first.root && _registeredProjects.add(root)) {
              _saveSetting(
                  projects.first, 'projects', _registeredProjects.toList());
            }
          }
        } on FileSystemException {
          _notice = 'Project directory not found';
        }
      case '/worktrees':
        final project = _project;
        final worktrees = await workspaceWorktrees(project.root);
        if (_closed.isCompleted || !identical(project, _project)) return;
        for (final checkout in worktrees) {
          if (Directory(checkout).existsSync()) _register(checkout);
        }
        _focusProject(_ProjectSection.workspaces);
        _notice =
            worktrees.isEmpty ? 'No linked Git worktrees' : 'Worktrees listed';
      case '/find':
        if (value.isEmpty) {
          _browse(_project.directory);
        } else {
          _project
            ..query = value
            ..fileIndex = 0
            ..files = findWorkspaceFiles(_project.root, value);
        }
        _focusProject(_ProjectSection.files);
      case '/files':
        _focusProject(_ProjectSection.files);
      case '/agents':
        _focus(_Panel.agents);
      case '/board':
        _focus(_Panel.board);
      case '/add':
        if (value.isEmpty) {
          _prepare('/add ');
        } else {
          _addTask(value);
        }
      case '/git':
        _focus(_Panel.git);
      case '/db':
        _focus(_Panel.database);
      case '/connect':
        await _connectDatabase(value);
      case '/forget-db':
        _forgetDatabase(value);
      case '/draft':
        _project
          ..input = _project.draft
          ..cursor = _project.draft.runes.length;
        _clearPreview();
      case '/clear':
        _project
          ..draft = ''
          ..attachments.clear();
        _clearPreview();
        _notice = 'Draft cleared';
      case '/stop':
        _stopAgent(_project);
      case '/candidate':
        final candidate = _project.developmentSession;
        if (candidate == null) {
          _notice = 'No candidate workspace for this project';
        } else {
          _select(_register(candidate.directory));
        }
      case '/new':
        if (_project.agentRunning) {
          _notice = 'Stop the active turn before starting a new session';
        } else {
          _project
            ..developmentSession = null
            ..conversation.clear()
            ..conversationScroll = 0;
          _clearPreview();
          _notice = 'New agent session';
        }
      case '/verify':
        await _verify(_project);
      case '/checks':
        final checks = _project.checks;
        if (checks == null) {
          _notice = 'Run /verify to collect local check results';
        } else {
          _show('Local checks', formatLocalChecks(checks));
        }
      case '/refresh':
        await _refresh(_project);
        _notice = 'Workspace refreshed';
      case '/quit':
        _exit();
      case '/help':
        _showHelp();
      default:
        _notice = 'Unknown command. Type /help.';
    }
  }

  Future<void> _connectDatabase(String value) async {
    final parts = value.indexOf(' ');
    if (parts < 0 || value.substring(parts + 1).trim().isEmpty) {
      _notice = 'Use /connect sqlite <path> or /connect postgres <ENV>';
      return;
    }
    final project = _project;
    final engine = value.substring(0, parts);
    final source = value.substring(parts + 1).trim();
    final connection = workspaceDatabase(
      engine,
      engine == 'sqlite'
          ? path.normalize(path.join(project.root, source))
          : source,
    );
    if (connection == null) {
      _notice =
          'Choose SQLite with a file path, or PostgreSQL with an environment variable name.';
      return;
    }
    await _inspectDatabase(project, connection, save: true);
  }

  Future<void> _inspectDatabase(
    _Project project,
    WorkspaceDatabase connection, {
    bool save = false,
  }) async {
    if (project.inspectingDatabase) {
      _notice = 'Database inspection already running';
      return;
    }
    project.inspectingDatabase = true;
    _notice = 'Inspecting database schema…';
    _draw();
    try {
      final preview = connection.engine == 'sqlite'
          ? inspectSqlite(connection.source)
          : await inspectPostgres(connection.source);
      if (_closed.isCompleted) return;
      if (identical(project, _project)) {
        _notice = 'Database schema loaded';
        _show(
          connection.engine == 'sqlite'
              ? path.basename(connection.source)
              : 'PostgreSQL · ${connection.source}',
          preview,
        );
      }
      if (save && !project.connections.contains(connection)) {
        project.connections.add(connection);
        _saveConnections(project);
      }
    } on FormatException catch (error) {
      if (identical(project, _project)) _notice = error.message;
    } finally {
      project.inspectingDatabase = false;
      _draw();
    }
  }

  void _forgetDatabase(String source) {
    final project = _project;
    final count = project.connections.length;
    final filename = path.normalize(path.join(project.root, source));
    project.connections.removeWhere((connection) =>
        connection.source == source ||
        (connection.engine == 'sqlite' && connection.source == filename));
    if (project.connections.length == count) {
      _notice = 'Saved database reference not found';
      return;
    }
    project.databaseIndex = 0;
    _notice = 'Removed saved database reference';
    _saveConnections(project);
  }

  void _saveConnections(_Project project) => _saveSetting(
        project,
        'connections',
        [
          for (final connection in project.connections)
            {'engine': connection.engine, 'source': connection.source},
        ],
      );

  int _register(String root) {
    final existing = projects.indexWhere((project) => project.root == root);
    if (existing >= 0) return existing;
    projects.add(_loadProject(root));
    return projects.length - 1;
  }

  void _select(int index) {
    _projectIndex = index;
    _projectCursor = index;
    _restoreRightPanel();
    _notice = 'Workspace: ${_project.name}';
    _focus(_Panel.composer);
    unawaited(_refresh(_project));
  }

  void _show(String title, String content) {
    _project
      ..previewTitle = title
      ..preview = const LineSplitter().convert(content)
      ..previewOffset = 0;
    _focus(_Panel.composer);
    _draw();
  }

  void _clearPreview() {
    _project
      ..previewTitle = null
      ..preview = []
      ..previewOffset = 0;
  }

  void _prepare(String text) {
    _project
      ..input = text
      ..cursor = text.runes.length;
    _focus(_Panel.composer);
  }

  WorkspaceTask? get _selectedTask {
    final tasks = _orderedTasks;
    if (tasks.isEmpty) return null;
    return tasks.firstWhere(
      (task) => task.id == _project.taskCursor,
      orElse: () => tasks.first,
    );
  }

  List<WorkspaceTask> get _orderedTasks => [
        for (final stage in TaskStage.values)
          ..._project.tasks.where((task) => task.stage == stage),
      ];

  void _addTask(String title) {
    final project = _project;
    try {
      project.tasks = project.board.add(title);
      project.taskCursor = project.tasks.last.id;
      _focus(_Panel.board);
      _notice = 'Added #${project.taskCursor} to Backlog';
    } on Object {
      _notice = 'Could not save the task. Draft retained.';
      _prepare('/add $title');
    }
  }

  void _moveTask(int direction) {
    final task = _selectedTask;
    if (task == null) return;
    try {
      _project.tasks = _project.board.move(task.id, direction);
      _project.taskCursor = task.id;
      final saved = _selectedTask;
      _notice = saved == null
          ? 'Task unavailable'
          : '#${saved.id} → ${saved.stage.label}';
    } on Object {
      _notice = 'Could not save the task move';
    }
  }

  Future<void> _sendToAgent(_Project project, String prompt) async {
    final agent = _agents[project.selectedAgent!];
    if (!agent.installed) {
      project.draft = prompt;
      _notice =
          '${agent.name} is unavailable. Choose another profile in Agents.';
      return;
    }
    if (agent.executable != 'codex') {
      project.draft = prompt;
      _notice = '${agent.name} is detected. Select Codex to run this draft.';
      return;
    }
    if (project.agentRunning) {
      project
        ..input = prompt
        ..cursor = prompt.runes.length;
      _notice = 'An agent turn is running. Use /stop to cancel it.';
      return;
    }

    project
      ..agentRunning = true
      ..awaitingReply = true
      ..cancelRequested = false;
    project.agentClock
      ..reset()
      ..start();
    _activityTimer ??= Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (_project.awaitingReply) _draw();
    });
    _clearPreview();
    _logTurn(project, 'You · $prompt');
    try {
      final session = project.developmentSession ??=
          await DevelopmentSession.create(project.root);
      if (project.cancelRequested) return;
      if (identical(project, _project)) {
        _notice = 'Codex running · ${session.name}';
        _draw();
      }
      final context = [
        prompt,
        if (project.attachments.isNotEmpty) ...[
          '',
          'Files selected in Harpy:',
          for (final file in project.attachments) '- $file',
        ],
      ].join('\n');
      final status = await session.send(
        context,
        onMessage: (message) => _logTurn(project, message),
        onReply: (message) {
          project.awaitingReply = false;
          _logTurn(project, message);
        },
      );
      if (identical(project, _project) && !project.cancelRequested) {
        _notice = status == 0
            ? 'Turn finished · /candidate opens changes'
            : 'Turn failed · see session output';
      }
    } on ProcessException {
      _logTurn(project, 'Could not start Codex. Check the executable on PATH.');
    } on FormatException catch (error) {
      _logTurn(project, error.message);
    } finally {
      project
        ..agentRunning = false
        ..awaitingReply = false;
      project.agentClock.stop();
      if (!projects.any((item) => item.agentRunning)) {
        _activityTimer?.cancel();
        _activityTimer = null;
      }
      if (identical(project, _project) && project.cancelRequested) {
        _notice = 'Agent turn cancelled';
      }
      _draw();
    }
  }

  void _logTurn(_Project project, String text) {
    project.conversation.addAll(const LineSplitter().convert(text));
    if (project.conversation.length > 180) {
      project.conversation.removeRange(0, project.conversation.length - 180);
    }
    project.conversationScroll = 0;
    if (identical(project, _project)) _draw();
  }

  void _stopAgent(_Project project) {
    if (!project.agentRunning) {
      _notice = 'No agent turn to stop';
      return;
    }
    project.cancelRequested = true;
    project.developmentSession?.cancel();
    _notice = 'Stopping agent turn';
  }

  Future<void> _verify(_Project project) async {
    if (project.verification != null) {
      _notice = 'Local checks are already running';
      return;
    }
    final verification = LocalVerification(project.root);
    project.verification = verification;
    try {
      final checks = await verification.run(onStart: (command) {
        if (identical(project, _project)) {
          _notice = 'Running $command';
          _draw();
        }
      });
      project.checks = checks;
      if (!_closed.isCompleted && identical(project, _project)) {
        final status = localChecksPassed(checks) ? 'passed' : 'failed';
        _notice = 'Local checks $status';
        _show(_notice, formatLocalChecks(checks));
      }
    } finally {
      project.verification = null;
      _draw();
    }
  }

  void _chooseAgent(int index) {
    _project.agentCursor = index;
    if (index == 0) {
      _project.selectedAgent = null;
      _notice = 'Local mode · /verify runs checks';
      _saveSetting(_project, 'agent', null);
      return;
    }
    final agent = _agents[index - 1];
    if (agent.installed) {
      _project.selectedAgent = index - 1;
      _notice = 'Selected ${agent.name} for this workspace';
      _saveSetting(_project, 'agent', agent.executable);
    } else {
      _notice = '${agent.executable} is not available on PATH';
    }
  }

  List<_Command> get _commands => [
        for (final panel in _Panel.values)
          (label: 'Open ${_panelName(panel)}', run: () => _focus(panel)),
        (label: 'Run local checks', run: () => unawaited(_verify(_project))),
        (label: 'Open candidate', run: () => unawaited(_command('/candidate'))),
        (label: 'Stop agent', run: () => _stopAgent(_project)),
        (label: 'Add task', run: () => _prepare('/add ')),
        (label: 'Find a file', run: () => _prepare('/find ')),
        (label: 'Register project', run: () => _prepare('/project ')),
        (label: 'Show keyboard help', run: _showHelp),
      ];

  List<_Command> get _filteredCommands {
    final query = _paletteQuery.toLowerCase();
    return _commands
        .where((command) => command.label.toLowerCase().contains(query))
        .toList();
  }

  void _paletteKey(String key) {
    final options = _filteredCommands;
    switch (key) {
      case '\x1b':
      case '\x10':
        _paletteOpen = false;
      case '\x1b[A':
      case '\x1b[B':
        final step = key == '\x1b[A' ? -1 : 1;
        _paletteCursor =
            (_paletteCursor + step).clamp(0, max(0, options.length - 1));
      case '\r':
      case '\n':
        if (options.isNotEmpty) {
          _paletteOpen = false;
          options[_paletteCursor.clamp(0, options.length - 1)].run();
        }
      case '\x7f':
      case '\b':
        final runes = _paletteQuery.runes.toList();
        if (runes.isNotEmpty) runes.removeLast();
        _paletteQuery = String.fromCharCodes(runes);
        _paletteCursor = 0;
      default:
        if (_paletteQuery.length < 100 &&
            !key.startsWith('\x1b') &&
            key.runes.first >= 32) {
          _paletteQuery += key;
          _paletteCursor = 0;
        }
    }
  }

  void _mouse(int button, int column, int row) {
    for (final hit in _hits.reversed) {
      if (row < hit.top ||
          row > hit.bottom ||
          column < hit.left ||
          column > hit.right) {
        continue;
      }
      if (button == 0) {
        hit.action();
      } else if (button == 64 || button == 65) {
        if (hit.panel case final panel?) _focus(panel);
        _move(button == 64 ? -3 : 3);
      }
      return;
    }
  }

  void _showHelp() => _show('Workspace commands', '''
Tab / Shift-Tab          Move between panels
Ctrl-P                   Search commands
Ctrl-O / Ctrl-F          Projects / find a file
Mouse                    Click tabs or entries, scroll panels
Arrow keys / Enter       Select and open an item
Left arrow               Parent directory in Files
a                        Attach a selected file to the local draft
Esc                      Close preview
Ctrl-R                   Refresh   Ctrl-D Quit

/project <directory>    Register and open a workspace
/worktrees              List linked Git worktrees
/find <name>            Search project file names
/agents /board          Choose Local or an agent, or open the task board
/verify /checks         Run local checks or show the last result
/stop /candidate /new   Stop a turn, open worktree, or start a new session
/add <title>             Create a local task
Board: n / [ / ]         New task / move left or right
/files  /git  /db        Focus an inspector
/connect sqlite <path>   Open an existing SQLite file
/connect postgres <ENV> Inspect PostgreSQL using a URI from an environment variable
/forget-db <path|ENV>    Remove a saved database reference
/draft  /clear          Edit or clear the local draft''');
}
