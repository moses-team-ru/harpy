import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:harpy/src/cli/harpy_context.dart';
import 'package:harpy/src/cli/skill_manifest.dart';
import 'package:harpy/src/cli/startup_mark.dart';
import 'package:harpy/src/cli/workspace/agent_session.dart';
import 'package:harpy/src/cli/workspace/candidate_git.dart';
import 'package:harpy/src/cli/workspace/candidate_store.dart';
import 'package:harpy/src/cli/workspace/local_verification.dart';
import 'package:harpy/src/cli/workspace/workspace_control.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:harpy/src/cli/workspace/workspace_database.dart';
import 'package:harpy/src/cli/workspace/workspace_integrations.dart';
import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:harpy/src/cli/workspace/workspace_tasks.dart';
import 'package:harpy/src/runs/run_store.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as path;

part 'workspace_screen.dart';
part 'workspace_agent_controls.dart';
part 'workspace_integration_panel.dart';
part 'workspace_candidates.dart';
part 'workspace_preview.dart';
part 'workspace_chat_links.dart';
part 'workspace_chat_markdown.dart';
part 'workspace_preview_syntax.dart';

/// Opens Harpy's interactive workspace in the current terminal.
Future<void> runTerminalWorkspace({
  required String root,
  required String version,
}) async {
  await _TerminalWorkspace(await workspaceRoot(root), version).run();
}

enum _Panel {
  project,
  integrations,
  composer,
  agents,
  board,
  checks,
  git,
  database,
  query,
}

enum _ProjectSection { workspaces, files }

enum _ChatRole { user, agent, system }

enum _TurnResult { finished, failed, cancelled }

enum _CheckState { ready, queued, running, passed, failed, cancelled, skipped }

typedef _ChatMessage = ({
  _ChatRole role,
  String text,
  List<md.Node>? markdown,
  String? directory,
});

enum _SlashCommand {
  project('/project'),
  worktrees('/worktrees'),
  find('/find'),
  files('/files'),
  agents('/agents'),
  links('/links'),
  skill('/skill'),
  workflow('/workflow'),
  agentAction('/agent-action'),
  integrations('/integrations'),
  board('/board'),
  add('/add'),
  taskSpec('/task-spec'),
  taskRun('/task-run'),
  git('/git'),
  db('/db'),
  connect('/connect'),
  forgetDb('/forget-db'),
  draft('/draft'),
  clear('/clear'),
  stop('/stop'),
  candidate('/candidate'),
  newSession('/new'),
  verify('/verify'),
  checks('/checks'),
  runs('/runs'),
  refresh('/refresh'),
  quit('/quit'),
  help('/help');

  const _SlashCommand(this.text);
  final String text;

  static final byText = {for (final command in values) command.text: command};
}

class _TextInput {
  _TextInput([this.text = '']) : cursor = text.runes.length;

  String text;
  int cursor;
  List<({String text, int cursor})> _matches = const [];
  int _match = -1;

  void complete(List<String> Function(String) suggestions, {int? start}) {
    if (start == null && cursor != text.runes.length) return;
    if (_matches.isEmpty) {
      final runes = text.runes.toList();
      final offset = start ?? 0;
      final before = String.fromCharCodes(runes.take(offset));
      final token = String.fromCharCodes(runes.sublist(offset, cursor));
      final after = String.fromCharCodes(runes.skip(cursor));
      _matches = [
        for (final suggestion in suggestions(token))
          if (suggestion != token)
            (
              text: '$before$suggestion$after',
              cursor: offset + suggestion.runes.length,
            ),
      ];
      _match = -1;
    }
    if (_matches.isEmpty) return;
    _match = (_match + 1) % _matches.length;
    final next = _matches[_match];
    text = next.text;
    cursor = next.cursor;
    if (start == null &&
        _matches.length == 1 &&
        text.endsWith(path.separator)) {
      _matches = const [];
    }
  }

  void insert(String value) {
    if (text.length >= 2000) return;
    _matches = const [];
    final runes = text.runes.toList()..insertAll(cursor, value.runes);
    text = String.fromCharCodes(runes);
    cursor += value.runes.length;
  }

  void key(String key) {
    _matches = const [];
    switch (key) {
      case '\x7f':
      case '\b':
        if (cursor == 0) return;
        final runes = text.runes.toList()..removeAt(--cursor);
        text = String.fromCharCodes(runes);
      case '\x1b[3~':
        final runes = text.runes.toList();
        if (cursor < runes.length) {
          text = String.fromCharCodes(runes..removeAt(cursor));
        }
      case '\x15':
        text = '';
        cursor = 0;
      case '\x01':
      case '\x1b[H':
      case '\x1b[1~':
        cursor = 0;
      case '\x05':
      case '\x1b[F':
      case '\x1b[4~':
        cursor = text.runes.length;
      case '\x1b[D':
        cursor = max(0, cursor - 1);
      case '\x1b[C':
        cursor = min(text.runes.length, cursor + 1);
      default:
        if (key.runes.first >= 32 && !key.startsWith('\x1b')) insert(key);
    }
  }
}

enum _CardField {
  title('Title *'),
  description('Description'),
  spec('Spec file');

  const _CardField(this.label);
  final String label;
}

class _CardEditor {
  _CardEditor(this.task, this.field)
    : title = _TextInput(task?.title ?? ''),
      description = _TextInput(task?.description ?? ''),
      spec = _TextInput(task?.spec ?? '');

  final WorkspaceTask? task;
  final _TextInput title;
  final _TextInput description;
  final _TextInput spec;
  _CardField field;
  String? error;

  _TextInput get input => value(field);

  _TextInput value(_CardField field) => switch (field) {
    _CardField.title => title,
    _CardField.description => description,
    _CardField.spec => spec,
  };

  void step(int direction) => focus(
    _CardField.values[(field.index + direction) % _CardField.values.length],
  );

  void focus(_CardField value) {
    field = value;
    error = null;
  }
}

class _DatabaseView {
  _DatabaseView(this.connection, this.schema, this.endpoint);

  final WorkspaceDatabase connection;
  final WorkspaceDatabaseSchema schema;
  final WorkspaceDatabasePort? endpoint;
  WorkspaceDatabaseObject? object;
  _TextInput input = _TextInput();
  WorkspaceDatabaseRows? result;
  final columns = <WorkspaceDatabaseObject, List<WorkspaceDatabaseColumn>>{};
  bool schemaExpanded = false;
  String? schemaError;
  int schemaOffset = 0;
  int page = 0;
  String? submittedQuery;
  String? error;
  int offset = 0;
  int firstColumn = 0;
  bool running = false;
}

class _ConnectionForm {
  _ConnectionForm(this.engine);

  final String engine;
  final input = _TextInput();
  bool finding = false;
  List<WorkspaceDatabasePort>? ports;
  String? portError;
  int? portCursor;
  WorkspaceDatabasePort? endpoint;
  bool get canConnectWithoutUri => engine == 'redis' || engine == 'mongo';
}

class _Project {
  _Project(this.root)
    : files = workspaceFiles(root, '.'),
      board = WorkspaceBoard(root),
      candidates = CandidateStore(root),
      settings = WorkspaceSettings(root);

  final String root;
  String get name => path.basename(root);

  String directory = '.';
  String? query;
  List<WorkspaceFile> files;
  List<WorkspaceFile> databases = [];
  final connections = <WorkspaceDatabase>[];
  bool inspectingDatabase = false;
  int databaseRequest = 0;
  _DatabaseView? databaseView;
  _ConnectionForm? connectionForm;
  String rightPanel = 'git';
  WorkspaceGit git = (branch: 'Git loading', changes: [], available: false);
  int fileIndex = 0;
  int changeIndex = 0;
  int databaseIndex = 0;
  int previewOffset = 0;
  final WorkspaceBoard board;
  final CandidateStore candidates;
  _Project? candidateSource;
  String? openCandidateId;
  bool candidateActionRunning = false;
  ({String id, String commit})? candidateConfirmation;
  final WorkspaceSettings settings;
  _WorkspaceApproval? workspaceApproval;
  List<WorkspaceTask> tasks = [];
  int taskCursor = 0;
  int agentCursor = 0;
  int? selectedAgent;
  DevelopmentSession? developmentSession;
  bool agentRunning = false;
  String agentActivity = 'Waiting for reply';
  String? selectedSkill;
  List<WorkspaceIntegration> integrations = [];
  int integrationCursor = 0;
  String? integrationIssue;
  final agentClock = Stopwatch();
  bool cancelRequested = false;
  final conversation = <_ChatMessage>[];
  int conversationScroll = 0;
  _TurnResult? turnResult;
  LocalVerification? verification;
  String? checkCandidateCommit;
  String? runningCheck;
  List<LocalCheck>? checks;
  int checkIndex = 0;
  bool checksLogOpen = false;
  int checksOffset = 0;
  bool checksCancelled = false;
  String? cancelledCheck;

  LocalCheck? checkResult(int index) {
    final results = checks;
    return results != null && index < results.length ? results[index] : null;
  }

  _CheckState checkState(int index) {
    final command = 'dart ${localCheckArguments[index].join(' ')}';
    if (command == runningCheck && verification != null) {
      return command == cancelledCheck
          ? _CheckState.cancelled
          : _CheckState.running;
    }
    if (checkResult(index) case final result?) {
      if (command == cancelledCheck) return _CheckState.cancelled;
      return result.exitCode == 0 ? _CheckState.passed : _CheckState.failed;
    }
    if (checksCancelled) return _CheckState.skipped;
    return verification == null ? _CheckState.ready : _CheckState.queued;
  }

  _TextInput composer = _TextInput();
  _CardEditor? cardEditor;
  String draft = '';
  final attachments = <String>[];
  String? previewTitle;
  String? previewConfirmCommand;
  String preview = '';
  _PreviewFormat previewFormat = _PreviewFormat.text;
  WorkspaceChange? previewChange;
  bool previewIsDiff = false;
  int previewWidth = 0;
  List<_Line> previewRows = [];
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
  var _frameLeft = 0;
  var _frameTop = 0;
  var _paletteOpen = false;
  var _helpOpen = false;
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
  static final _databaseActions = workspaceDatabaseEngines.keys.toList(
    growable: false,
  );
  var _notice = 'Local mode · /verify runs checks';
  var _keys = '';
  var _pasting = false;
  var _previewRequest = 0;
  Timer? _escapeTimer;
  Timer? _activityTimer;

  _Project get _project => projects[_projectIndex];

  _Project _loadProject(String root) {
    final project = _Project(root);
    try {
      final settings = project.settings.read();
      final savedSkill = settings['skill'];
      if (savedSkill is String &&
          harpySkill(savedSkill) != null &&
          settings['integration:harpy:$savedSkill'] != false) {
        project.selectedSkill = savedSkill;
      }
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
    _rightPanel = _project.rightPanel == 'database'
        ? _Panel.database
        : _Panel.git;
  }

  Map<WorkspaceDatabase, String?> _databaseSources(_Project project) {
    final sources = <WorkspaceDatabase, String?>{
      for (final connection in project.connections) connection: null,
    };
    for (final file in project.databases) {
      final connection = (
        engine: 'sqlite',
        source: path.normalize(path.join(project.root, file.path)),
      );
      sources.putIfAbsent(connection, () => file.path);
    }
    if (project.databaseView case final view?) {
      // Keep the open database directly above its objects.
      final localPath = sources.remove(view.connection);
      sources[view.connection] = localPath;
    }
    return sources;
  }

  String _databaseSourceLabel(WorkspaceDatabase connection, String? localPath) {
    if (_project.databaseView case final view?
        when view.connection == connection) {
      if (view.endpoint case final endpoint?) {
        return '${endpoint.container} · ${workspaceDatabasePortLabel(endpoint)}';
      }
    }
    if (connection.engine == 'sqlite') {
      return localPath ?? path.basename(connection.source);
    }
    return '${workspaceDatabaseEngines[connection.engine]} · ${connection.source}';
  }

  List<String> get _databaseEntries => [
    for (final engine in _databaseActions)
      if (engine == 'sqlite')
        'Open SQLite file…'
      else
        'Connect ${workspaceDatabaseEngines[engine]}…',
    for (final source in _databaseSources(_project).entries)
      _databaseSourceLabel(source.key, source.value),
    if (_project.databaseView case final view?)
      for (final object in view.schema.objects)
        '${object.kind}  ${workspaceDatabaseObjectName(object)}',
  ];

  int get _databaseObjectStart =>
      _databaseActions.length + _databaseSources(_project).length;

  List<_Panel> get _focusOrder => [
    for (final panel in _Panel.values)
      if (panel != _Panel.query ||
          _project.databaseView != null ||
          _project.connectionForm != null)
        panel,
  ];

  _TextInput? get _databaseInput =>
      _project.connectionForm?.input ?? _project.databaseView?.input;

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
        _subscriptions.add(
          ProcessSignal.sigwinch.watch().listen((_) => _draw()),
        );
        for (final signal in [
          ProcessSignal.sigint,
          ProcessSignal.sigterm,
          ProcessSignal.sighup,
        ]) {
          _subscriptions.add(
            signal.watch().listen((_) {
              if (signal == ProcessSignal.sigint && _project.agentRunning) {
                _stopAgent(_project);
                _draw();
              } else {
                _exit();
              }
            }),
          );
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
        final mouse = RegExp(
          r'^\x1b\[<(\d+);(\d+);(\d+)([Mm])',
        ).firstMatch(_keys);
        if (mouse == null) {
          if (_keys.length < 32) break;
          _keys = '';
          break;
        }
        _keys = _keys.substring(mouse.end);
        if (!_pasting && mouse.group(4) == 'M') {
          _mouse(
            int.parse(mouse.group(1)!),
            int.parse(mouse.group(2)!),
            int.parse(mouse.group(3)!),
          );
        }
        continue;
      }
      // Application cursor mode sends SS3 in place of CSI for these keys.
      if (_keys.startsWith('\x1bO')) {
        if (_keys.length == 2) break;
        final key = _keys[2];
        if ('ABCDFH'.contains(key)) {
          _keys = _keys.substring(3);
          if (!_pasting) _key('\x1b[$key');
          continue;
        }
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
        if (!_paletteOpen && !_helpOpen && (rune >= 32 || key == '\n')) {
          final input = _panel == _Panel.board
              ? _project.cardEditor?.input
              : _panel == _Panel.composer
              ? _project.composer
              : _panel == _Panel.query
              ? _databaseInput
              : null;
          if (_panel == _Panel.query) {
            _project.connectionForm?.portCursor = null;
          }
          input?.insert(key == '\n' ? ' ' : key);
        }
      } else {
        _key(key);
      }
    }
    _draw();
  }

  void _key(String key) {
    if (key == '\x07') {
      _helpOpen = !_helpOpen;
      return;
    }
    final editing = _panel == _Panel.board ? _project.cardEditor : null;
    if (key != '\x03' && key != '\x04' && key != '\x11') {
      if (_helpOpen) {
        if (key == '\x1b') _helpOpen = false;
        if (key == '\x10') _openPalette();
        return;
      }
      if (!_paletteOpen && editing != null) {
        _cardKey(editing, key);
        return;
      }
    }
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
        if ((_panel, _project.connectionForm) case (
          _Panel.query,
          final form?,
        ) when form.engine == 'sqlite') {
          form.input.complete(_fileChoices);
          return;
        }
        if ((_panel, _project.connectionForm, _project.databaseView) case (
          _Panel.query,
          null,
          final view?,
        ) when workspaceDatabaseUsesSql(view.connection)) {
          unawaited(_completeDatabaseQuery(view));
          return;
        }
        if (_panel == _Panel.composer &&
            _project.composer.text.startsWith('/')) {
          _project.composer.complete(_commandChoices);
          return;
        }
        final panels = _focusOrder;
        _focus(panels[(panels.indexOf(_panel) + 1) % panels.length]);
        return;
      case '\x1b[Z':
        final panels = _focusOrder;
        _focus(panels[(panels.indexOf(_panel) - 1) % panels.length]);
        return;
      case '\x10':
        _openPalette();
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
      case '\x14':
        if ((_panel, _project.previewChange) case (
          _Panel.composer,
          final change?,
        )) {
          unawaited(
            _openGitChange(_project, change, diff: !_project.previewIsDiff),
          );
        }
        return;
      case '\x1b':
        if (_panel == _Panel.integrations) {
          _centerPanel = _Panel.composer;
          _focus(_Panel.project);
          return;
        }
        if (_panel == _Panel.checks && _project.checksLogOpen) {
          _project.checksLogOpen = false;
          return;
        }
        if (_panel == _Panel.query) {
          _project
            ..databaseRequest += 1
            ..connectionForm = null
            ..databaseView = null
            ..databaseIndex = 0;
        }
        _clearPreview();
        _focus(_Panel.composer);
        return;
      case '\x1b[A':
      case '\x1b[B':
        _move(key == '\x1b[A' ? -1 : 1);
        return;
      case '\x1b[5~':
      case '\x1b[6~':
        final direction = key == '\x1b[5~' ? -1 : 1;
        final view = _project.databaseView;
        if (_panel == _Panel.query &&
            view != null &&
            _project.connectionForm == null) {
          unawaited(_pageDatabaseResults(view, direction));
        } else if (_panel == _Panel.database &&
            view != null &&
            view.schemaExpanded &&
            view.object != null &&
            _project.databaseIndex ==
                _databaseObjectStart +
                    view.schema.objects.indexOf(view.object!)) {
          final count = view.columns[view.object]?.length ?? 0;
          view.schemaOffset = (view.schemaOffset + direction).clamp(
            0,
            max(0, count - 1),
          );
        } else {
          _move(direction * 10);
        }
        return;
      case '\x1b[1;5D':
      case '\x1b[1;5C':
        if (_panel == _Panel.query && _project.connectionForm == null) {
          if (_project.databaseView case final view?) {
            final count = view.result?.columns.length ?? 0;
            view.firstColumn =
                (view.firstColumn + (key == '\x1b[1;5D' ? -1 : 1)).clamp(
                  0,
                  max(0, count - 1),
                );
          }
        }
        return;
      case '\x1b[D':
      case '\x1b[C':
        if (_panel == _Panel.checks) {
          if (!_project.checksLogOpen) _move(key == '\x1b[D' ? -1 : 1);
        } else if (_panel == _Panel.query) {
          _databaseInput?.key(key);
        } else if (_panel == _Panel.composer) {
          _project.composer.key(key);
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

    if (_panel == _Panel.integrations && key == ' ') {
      _toggleIntegration();
    } else if (_panel == _Panel.project && key == 'i') {
      _focus(_Panel.integrations);
    } else if (_panel == _Panel.query) {
      if ((key, _project.connectionForm) case ('\x0c', final form?)) {
        unawaited(_findContainerPorts(form));
      } else {
        _project.connectionForm?.portCursor = null;
        _databaseInput?.key(key);
      }
    } else if (_panel == _Panel.composer) {
      _project.composer.key(key);
    } else if ((_panel == _Panel.project &&
            _projectSection == _ProjectSection.files) &&
        key == 'a') {
      _attachFile();
    } else if (_panel == _Panel.checks) {
      final running = _project.verification != null;
      if ((key == 'r' && !running) || (key == 's' && running)) {
        _activateChecks();
      }
    } else if (_panel == _Panel.board) {
      switch (key) {
        case 'n':
          _editCard(null);
        case 'e':
          _editCard(_selectedTask);
        case 's':
          if (_selectedTask case final task?) {
            _editCard(task, field: _CardField.spec);
          }
        case 'r':
          unawaited(_runTask());
        case '[':
          _moveTask(-1);
        case ']':
          _moveTask(1);
      }
    }
  }

  void _focus(_Panel panel) {
    if (panel == _Panel.query && _databaseInput == null) {
      _focus(_Panel.composer);
      return;
    }
    if (panel == _Panel.integrations && _centerPanel != panel) {
      _reloadIntegrations(_integrationProject);
    }
    _panel = panel;
    _paletteOpen = false;
    _helpOpen = false;
    if (panel == _Panel.composer ||
        panel == _Panel.agents ||
        panel == _Panel.board ||
        panel == _Panel.integrations ||
        panel == _Panel.checks ||
        panel == _Panel.query) {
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
      case _Panel.integrations:
        final project = _integrationProject;
        project.integrationCursor = move(
          project.integrationCursor,
          project.integrations.length,
        );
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
        _project.changeIndex = move(
          _project.changeIndex,
          _project.git.changes.length,
        );
      case _Panel.database:
        _project.databaseIndex = move(
          _project.databaseIndex,
          _databaseEntries.length,
        );
      case _Panel.agents:
        _project.agentCursor = move(_project.agentCursor, _agents.length + 1);
      case _Panel.board:
        final tasks = _orderedTasks;
        final selected = tasks.indexWhere(
          (task) => task.id == _project.taskCursor,
        );
        if (tasks.isNotEmpty) {
          _project.taskCursor = tasks[move(max(0, selected), tasks.length)].id;
        }
      case _Panel.query:
        if (_project.connectionForm case final form?) {
          final count = form.ports?.length ?? 0;
          if (count > 0) {
            final next = ((form.portCursor ?? -1) + delta).clamp(-1, count - 1);
            form.portCursor = next < 0 ? null : next;
          }
        } else if (_project.databaseView case final view?) {
          view.offset = move(view.offset, view.result?.rows.length ?? 0);
        }
      case _Panel.checks:
        if (_project.checksLogOpen) {
          _project.checksOffset = max(0, _project.checksOffset + delta);
        } else {
          _project.checkIndex = move(
            _project.checkIndex,
            localCheckArguments.length,
          );
        }
      case _Panel.composer:
        final project = _project;
        if (project.previewTitle != null) {
          project.previewOffset = move(
            project.previewOffset,
            project.previewRows.length,
          );
        } else {
          project.conversationScroll = max(
            0,
            project.conversationScroll - delta,
          );
        }
    }
  }

  Future<void> _activate() async {
    final project = _project;
    switch (_panel) {
      case _Panel.integrations:
        _toggleIntegration();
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
        } else if (isWorkspaceSqliteFile(file.path)) {
          await _openWorkspaceSqlite(project, file.path);
        } else {
          _showFile(project, file.path);
        }
      case _Panel.git:
        if (project.git.changes.isEmpty) return;
        final change =
            project.git.changes[project.changeIndex.clamp(
              0,
              project.git.changes.length - 1,
            )];
        await _openGitChange(project, change);
      case _Panel.database:
        final index = project.databaseIndex.clamp(
          0,
          _databaseEntries.length - 1,
        );
        if (index < _databaseActions.length) {
          project.connectionForm = _ConnectionForm(_databaseActions[index]);
          _focus(_Panel.query);
        } else if (index < _databaseObjectStart) {
          final source = _databaseSources(
            project,
          ).entries.elementAt(index - _databaseActions.length);
          if (source.value case final localPath?) {
            await _openWorkspaceSqlite(project, localPath);
          } else {
            final active = project.databaseView;
            await _inspectDatabase(
              project,
              source.key,
              endpoint: active?.connection == source.key
                  ? active?.endpoint
                  : null,
            );
          }
        } else if (project.databaseView case final view?) {
          if (view.running) return;
          final object = view.schema.objects[index - _databaseObjectStart];
          if (object == view.object &&
              workspaceDatabaseUsesSql(view.connection)) {
            view.schemaExpanded = !view.schemaExpanded;
            if (view.schemaExpanded) await _loadDatabaseColumns(view, object);
            return;
          }
          view
            ..object = object
            ..schemaExpanded = workspaceDatabaseUsesSql(view.connection)
            ..schemaOffset = 0
            ..schemaError = null
            ..input = _TextInput(
              workspaceDatabaseObjectQuery(view.connection, object),
            )
            ..result = null;
          project.connectionForm = null;
          _focus(_Panel.query);
          await Future.wait([
            _runDatabaseQuery(view),
            if (view.schemaExpanded) _loadDatabaseColumns(view, object),
          ]);
        }
      case _Panel.query:
        if (project.connectionForm case final form?) {
          if (form.portCursor case final index?) {
            await _chooseContainerPort(form, form.ports![index]);
          } else {
            await _submitConnectionForm(form);
          }
        } else if (project.databaseView case final view?) {
          await _runDatabaseQuery(view);
        }
      case _Panel.agents:
        _chooseAgent(project.agentCursor);
      case _Panel.board:
        _editCard(_selectedTask);
      case _Panel.checks:
        if (!project.checksLogOpen) _openCheckLog(project.checkIndex);
      case _Panel.composer:
        var input = project.composer.text.trim();
        if (input.isEmpty) {
          input = project.previewConfirmCommand ?? '';
          project.previewConfirmCommand = null;
        }
        if (input.isEmpty) return;
        project.composer = _TextInput();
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
    switch (_SlashCommand.byText[command]) {
      case _SlashCommand.project:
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
                projects.first,
                'projects',
                _registeredProjects.toList(),
              );
            }
          }
        } on FileSystemException {
          _notice = 'Project directory not found';
        }
      case _SlashCommand.worktrees:
        final project = _project;
        final worktrees = await workspaceWorktrees(project.root);
        if (_closed.isCompleted || !identical(project, _project)) return;
        for (final checkout in worktrees) {
          if (Directory(checkout).existsSync()) _register(checkout);
        }
        _focusProject(_ProjectSection.workspaces);
        _notice = worktrees.isEmpty
            ? 'No linked Git worktrees'
            : 'Worktrees listed';
      case _SlashCommand.find:
        if (value.isEmpty) {
          _browse(_project.directory);
        } else {
          _project
            ..query = value
            ..fileIndex = 0
            ..files = findWorkspaceFiles(_project.root, value);
        }
        _focusProject(_ProjectSection.files);
      case _SlashCommand.files:
        _focusProject(_ProjectSection.files);
      case _SlashCommand.agents:
        _focus(_Panel.agents);
      case _SlashCommand.integrations:
        _focus(_Panel.integrations);
      case _SlashCommand.skill:
        final project = _integrationProject;
        _reloadIntegrations(project);
        final names = project.integrations
            .where((item) => item.enabled && item.bundled && !item.isMcp)
            .map((item) => item.name);
        if (value.isEmpty) {
          _show(
            'Harpy skills',
            '${harpySkillCatalogFor(names)}\nUse /skill <name> or /skill auto. Manage skills in /integrations.',
          );
        } else if (value == 'auto' || names.contains(value)) {
          project.selectedSkill = value == 'auto' ? null : value;
          final skill = inspectBundledSkill(project.root, value, version);
          final status = skill?['status'];
          _notice = project.selectedSkill != null
              ? 'Harpy skill · $value'
                    '${status != null && status != 'missing' ? ' · workspace $status' : ''}'
              : 'Harpy skill · Auto';
          _saveSetting(project, 'skill', project.selectedSkill);
          _clearPreview();
        } else {
          _notice = 'Skill disabled or unknown. Use /integrations.';
        }
      case _SlashCommand.workflow:
        _runWorkflow(value);
      case _SlashCommand.agentAction:
        await _workspaceApprovalCommand(value);
      case _SlashCommand.board:
        _focus(_Panel.board);
      case _SlashCommand.add:
        if (value.isEmpty) {
          _prepare('/add ');
        } else {
          _addTaskCommand(value);
        }
      case _SlashCommand.taskSpec:
        _linkTask(value);
      case _SlashCommand.taskRun:
        await _runTask();
      case _SlashCommand.git:
        _focus(_Panel.git);
      case _SlashCommand.db:
        _focus(_Panel.database);
      case _SlashCommand.connect:
        await _connectDatabase(value);
      case _SlashCommand.forgetDb:
        _forgetDatabase(value);
      case _SlashCommand.draft:
        _project.composer = _TextInput(_project.draft);
        _clearPreview();
        _focus(_Panel.composer);
      case _SlashCommand.clear:
        _project
          ..draft = ''
          ..attachments.clear();
        _clearPreview();
        _notice = 'Draft cleared';
      case _SlashCommand.stop:
        _stopAgent(_project);
      case _SlashCommand.candidate:
        await _candidateCommand(value);
      case _SlashCommand.newSession:
        if (_project.agentRunning) {
          _notice = 'Stop the active turn before starting a new session';
        } else {
          _project
            ..developmentSession = null
            ..conversation.clear()
            ..conversationScroll = 0
            ..turnResult = null;
          _clearPreview();
          _notice = 'New agent session';
        }
      case _SlashCommand.verify:
        await _verify(_project);
      case _SlashCommand.checks:
        _project.checksLogOpen = false;
        _focus(_Panel.checks);
      case _SlashCommand.links:
        await _chatLinkCommand(value);
      case _SlashCommand.runs:
        _showRunEvidence(value);
      case _SlashCommand.refresh:
        await _refresh(_project);
        _notice = 'Workspace refreshed';
      case _SlashCommand.quit:
        _exit();
      case _SlashCommand.help:
        _openPalette();
      case null:
        _notice = 'Unknown command. Type /help.';
    }
  }

  Future<void> _openWorkspaceSqlite(_Project project, String relative) async {
    final filename = workspaceDatabasePath(project.root, relative);
    if (filename == null) {
      _notice = 'Database is unavailable for preview.';
      return;
    }
    await _inspectDatabase(project, (engine: 'sqlite', source: filename));
  }

  Future<void> _chooseContainerPort(
    _ConnectionForm form,
    WorkspaceDatabasePort endpoint,
  ) async {
    if (_project.inspectingDatabase) return;
    form
      ..endpoint = endpoint
      ..portCursor = null;
    if (form.canConnectWithoutUri || form.input.text.trim().isNotEmpty) {
      await _submitConnectionForm(form);
    }
  }

  Future<void> _submitConnectionForm(_ConnectionForm form) async {
    final value = form.input.text.trim();
    final endpoint = form.endpoint;
    if (value.isEmpty && endpoint != null && form.canConnectWithoutUri) {
      await _inspectDatabase(_project, (
        engine: form.engine,
        source: '',
      ), endpoint: endpoint);
    } else if (value.isNotEmpty) {
      await _connectDatabase('${form.engine} $value', endpoint: endpoint);
    }
  }

  Future<void> _connectDatabase(
    String value, {
    WorkspaceDatabasePort? endpoint,
  }) async {
    final parts = value.indexOf(' ');
    if (parts < 0 || value.substring(parts + 1).trim().isEmpty) {
      _notice =
          'Use /connect sqlite <path> or /connect postgres|mysql|mongo|redis <ENV>';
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
          'Choose SQLite with a path, or a network engine with an environment variable name.';
      return;
    }
    await _inspectDatabase(
      project,
      connection,
      save: endpoint == null,
      endpoint: endpoint,
    );
  }

  Future<void> _inspectDatabase(
    _Project project,
    WorkspaceDatabase connection, {
    bool save = false,
    WorkspaceDatabasePort? endpoint,
  }) async {
    if (project.inspectingDatabase) {
      _notice = 'Database inspection already running';
      return;
    }
    project.inspectingDatabase = true;
    final request = ++project.databaseRequest;
    _notice = 'Inspecting database schema…';
    _draw();
    try {
      final schema = await inspectWorkspaceDatabase(
        connection,
        endpoint: endpoint,
      );
      if (_closed.isCompleted || request != project.databaseRequest) return;
      project
        ..databaseView = _DatabaseView(connection, schema, endpoint)
        ..connectionForm = null;
      if (save && !project.connections.contains(connection)) {
        project.connections.add(connection);
        _saveConnections(project);
      }
      final objectsStart =
          _databaseActions.length + _databaseSources(project).length;
      project.databaseIndex = endpoint != null && schema.objects.isNotEmpty
          ? objectsStart
          : objectsStart - 1;
      if (identical(project, _project)) {
        _notice = 'Database schema loaded';
        if (_rightPanel != _Panel.database) _focus(_Panel.database);
        _focus(_Panel.query);
      }
    } on FormatException catch (error) {
      if (identical(project, _project) && request == project.databaseRequest) {
        _notice = error.message;
      }
    } finally {
      project.inspectingDatabase = false;
      _draw();
    }
  }

  Future<void> _loadDatabaseColumns(
    _DatabaseView view,
    WorkspaceDatabaseObject object,
  ) async {
    if (view.columns.containsKey(object)) return;
    try {
      view.columns[object] = await describeWorkspaceDatabaseObject(
        view.connection,
        object,
        endpoint: view.endpoint,
      );
    } on FormatException catch (error) {
      if (view.object == object) view.schemaError = error.message;
    } finally {
      _draw();
    }
  }

  Future<void> _completeDatabaseQuery(_DatabaseView view) async {
    final input = view.input;
    final original = input.text;
    final cursor = input.cursor;
    final object =
        workspaceDatabaseQueryObject(view.schema, original) ?? view.object;
    if (object != null && !view.columns.containsKey(object)) {
      await _loadDatabaseColumns(view, object);
    }
    if (!identical(input, view.input) ||
        original != input.text ||
        cursor != input.cursor ||
        _panel != _Panel.query ||
        _project.databaseView != view) {
      return;
    }
    final (:start, :choices) = _databaseQueryChoices(view);
    input.complete((_) => choices, start: start);
    _draw();
  }

  ({int start, List<String> choices}) _databaseQueryChoices(
    _DatabaseView view,
  ) {
    final input = view.input;
    final before = String.fromCharCodes(input.text.runes.take(input.cursor));
    final token = RegExp(r'[\w."\x60]+$').firstMatch(before);
    final leading = before.substring(0, token?.start ?? before.length);
    final prefix = token?[0]?.toLowerCase() ?? '';
    final context = leading.trimRight().toUpperCase();
    String name(String value) =>
        workspaceDatabaseCompletionName(view.connection, value);
    final object =
        workspaceDatabaseQueryObject(view.schema, input.text) ?? view.object;
    final options = <String>{
      if (context.endsWith(' FROM'))
        for (final relation in view.schema.objects) ...[
          if (relation.schema case final schema?)
            '${name(schema)}.${name(relation.name)}',
          if (view.schema.objects
                  .where((item) => item.name == relation.name)
                  .length ==
              1)
            name(relation.name),
        ]
      else if (context.endsWith('ORDER'))
        'BY'
      else if (context.isEmpty)
        'SELECT'
      else ...[
        if (!context.contains(' FROM ') ||
            context.contains(' WHERE ') ||
            context.endsWith(' WHERE') ||
            context.contains(' ORDER BY ') ||
            context.endsWith(' ORDER BY'))
          ...?view.columns[object]?.map((column) => name(column.name)),
        if (context != 'SELECT' && !context.contains(' FROM ')) 'FROM',
        if (context.contains(' FROM ') &&
            !context.contains(' WHERE ') &&
            !context.contains(' ORDER BY ')) ...[
          'WHERE',
          'ORDER BY',
        ],
        if (context.contains(' WHERE ') && !context.contains(' ORDER BY '))
          'ORDER BY',
      ],
    };
    return (
      start: leading.runes.length,
      choices: options
          .where(
            (option) =>
                option.toLowerCase().startsWith(prefix) ||
                option
                    .toLowerCase()
                    .replaceAll(RegExp(r'["\x60]'), '')
                    .startsWith(prefix),
          )
          .toList(),
    );
  }

  Future<void> _pageDatabaseResults(_DatabaseView view, int direction) async {
    if (view.running || view.submittedQuery != view.input.text) return;
    final next = view.page + direction;
    if (next < 0 || (direction > 0 && !(view.result?.hasMore ?? false))) return;
    await _runDatabaseQuery(view, page: next);
  }

  Future<void> _runDatabaseQuery(_DatabaseView view, {int page = 0}) async {
    final query = view.input.text;
    if (view.running || query.trim().isEmpty) return;
    view
      ..running = true
      ..error = null
      ..result = null
      ..offset = 0
      ..firstColumn = 0;
    _draw();
    try {
      view.result = await queryWorkspaceDatabase(
        view.connection,
        view.schema,
        view.object,
        query,
        endpoint: view.endpoint,
        offset: page * workspaceDatabaseRowLimit,
      );
      view
        ..page = page
        ..submittedQuery = query;
    } on FormatException catch (error) {
      view.error = error.message;
    } finally {
      view.running = false;
      _draw();
    }
  }

  Future<void> _findContainerPorts(_ConnectionForm form) async {
    if (form.finding || form.engine == 'sqlite') return;
    form
      ..finding = true
      ..ports = null
      ..portError = null
      ..portCursor = null;
    _draw();
    try {
      form.ports = await workspaceDatabaseContainerPorts(form.engine);
    } on FormatException catch (error) {
      form.portError = error.message;
    } finally {
      form.finding = false;
      _draw();
    }
  }

  void _forgetDatabase(String source) {
    final project = _project;
    final count = project.connections.length;
    final filename = path.normalize(path.join(project.root, source));
    project.connections.removeWhere(
      (connection) =>
          connection.source == source ||
          (connection.engine == 'sqlite' && connection.source == filename),
    );
    if (project.connections.length == count) {
      _notice = 'Saved database reference not found';
      return;
    }
    project.databaseIndex = 0;
    _notice = 'Removed saved database reference';
    _saveConnections(project);
  }

  void _saveConnections(_Project project) =>
      _saveSetting(project, 'connections', [
        for (final connection in project.connections)
          {'engine': connection.engine, 'source': connection.source},
      ]);

  int _register(String root) {
    final existing = projects.indexWhere((project) => project.root == root);
    if (existing >= 0) return existing;
    projects.add(_loadProject(root));
    return projects.length - 1;
  }

  void _select(int index) {
    _previewRequest++;
    _projectIndex = index;
    _projectCursor = index;
    _restoreRightPanel();
    _notice = 'Workspace: ${_project.name}';
    _focus(_Panel.composer);
    unawaited(_refresh(_project));
  }

  Future<void> _openGitChange(
    _Project project,
    WorkspaceChange change, {
    bool? diff,
  }) async {
    final deleted = change.status.contains('D');
    final untracked = change.status == '??';
    final showDiff =
        diff ??
        (deleted ||
            (!untracked &&
                _filePreviewFormat(change.path) == _PreviewFormat.text));
    final linkedChange = untracked || deleted ? null : change;
    if (showDiff) {
      final request = ++_previewRequest;
      final content = await workspaceDiff(project.root, change);
      if (!_closed.isCompleted &&
          request == _previewRequest &&
          identical(project, _project)) {
        _show(
          'Diff · ${change.path}',
          content,
          change: linkedChange,
          diff: true,
        );
      }
    } else {
      _showFile(
        project,
        change.path,
        title: untracked ? 'Untracked file · ${change.path}' : change.path,
        change: linkedChange,
      );
    }
  }

  void _showFile(
    _Project project,
    String file, {
    String? title,
    WorkspaceChange? change,
  }) {
    final format = _filePreviewFormat(file);
    _show(
      title ?? file,
      workspaceFilePreview(
        project.root,
        file,
        numbered: format == _PreviewFormat.text,
      ),
      format: format,
      change: change,
    );
  }

  void _show(
    String title,
    String content, {
    _PreviewFormat format = _PreviewFormat.text,
    WorkspaceChange? change,
    bool diff = false,
    String? confirmCommand,
  }) {
    _previewRequest++;
    _project
      ..previewTitle = title
      ..previewConfirmCommand = confirmCommand
      ..preview = content
      ..previewFormat = format
      ..previewChange = change
      ..previewIsDiff = diff
      ..previewWidth = 0
      ..previewRows = []
      ..previewOffset = 0;
    _focus(_Panel.composer);
    _draw();
  }

  void _clearPreview() {
    _previewRequest++;
    _project
      ..previewTitle = null
      ..previewConfirmCommand = null
      ..previewChange = null
      ..previewIsDiff = false
      ..preview = ''
      ..previewWidth = 0
      ..previewRows = []
      ..previewOffset = 0;
  }

  void _prepare(String text) {
    _project.composer = _TextInput(text);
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

  void _editCard(WorkspaceTask? task, {_CardField field = _CardField.title}) {
    _project.cardEditor = _CardEditor(task, field);
    _focus(_Panel.board);
  }

  List<String> _specChoices(String prefix) =>
      _fileChoices(prefix, extension: '.md');

  List<String> _fileChoices(
    String prefix, {
    String? extension,
    bool directoriesOnly = false,
  }) {
    if (path.isAbsolute(prefix) ||
        prefix.split(path.separator).contains('..')) {
      return [];
    }
    final slash = prefix.lastIndexOf(path.separator);
    final parent = slash < 0 ? '.' : prefix.substring(0, slash);
    final leaf = prefix.substring(slash + 1).toLowerCase();
    final directory = prefix.substring(0, slash + 1);
    return [
      for (final entry in workspaceFiles(_project.root, parent))
        if (path.basename(entry.path).toLowerCase().startsWith(leaf) &&
            (entry.directory ||
                !directoriesOnly &&
                    (extension == null ||
                        path.extension(entry.path).toLowerCase() == extension)))
          '$directory${path.basename(entry.path)}${entry.directory ? path.separator : ''}',
    ];
  }

  List<String> _commandChoices(String text) {
    if (!text.startsWith('/')) return [];
    final separator = text.indexOf(' ');
    if (separator < 0) {
      return [
        for (final command in _SlashCommand.values)
          if (command.text.startsWith(text)) command.text,
      ]..sort();
    }
    final command = _SlashCommand.byText[text.substring(0, separator)];
    final value = text.substring(separator + 1);
    final values = switch (command) {
      _SlashCommand.taskSpec => _specChoices(value),
      _SlashCommand.project => _fileChoices(value, directoriesOnly: true),
      _SlashCommand.find => _fileChoices(value),
      _SlashCommand.candidate => _candidateChoices(value),
      _SlashCommand.skill => [
        'auto',
        ...harpySkillNames,
      ].where((skill) => skill.startsWith(value)),
      _SlashCommand.workflow => [
        for (final stage in HarpyWorkflowStage.values)
          if (stage.name.startsWith(value)) '${stage.name} ',
      ],
      _SlashCommand.connect when value.startsWith('sqlite ') => _fileChoices(
        value.substring(7),
      ).map((file) => 'sqlite $file'),
      _SlashCommand.connect => [
        for (final engine in _databaseActions)
          if (engine.startsWith(value)) '$engine ',
      ],
      _ => const <String>[],
    };
    return [
      for (final option in values) '${text.substring(0, separator + 1)}$option',
    ];
  }

  void _cardKey(_CardEditor editor, String key) {
    switch (key) {
      case '\x1b':
        _project.cardEditor = null;
      case '\t':
        if (editor.field == _CardField.spec) {
          editor.input.complete(_specChoices);
        } else {
          editor.step(1);
        }
      case '\x1b[B':
        editor.step(1);
      case '\x1b[Z':
      case '\x1b[A':
        editor.step(-1);
      case '\r':
      case '\n':
        _saveCard(editor);
      case '\x10':
        _openPalette();
      default:
        editor.input.key(key);
    }
  }

  void _saveCard(_CardEditor editor) {
    final project = _project;
    final task = editor.task;
    final title = editor.title.text.trim();
    final description = editor.description.text.trim();
    final filename = editor.spec.text.trim();
    if (title.isEmpty) {
      editor
        ..field = _CardField.title
        ..error = 'Enter a title for this card.';
      return;
    }
    final spec = filename.isEmpty
        ? null
        : filename == task?.spec
        ? filename
        : workspaceSpecPath(project.root, filename);
    if (spec == null && filename.isNotEmpty) {
      editor
        ..field = _CardField.spec
        ..error =
            'Spec file needs a project .md path. Put text in Description.';
      return;
    }
    try {
      if (task == null) {
        _addTask(title, description: description, spec: spec);
      } else {
        project.tasks = project.board.edit(
          task,
          title: title,
          description: description,
          spec: spec,
        );
        project.taskCursor = task.id;
        _notice = 'Saved #${task.id}';
      }
      project.cardEditor = null;
      _focus(_Panel.board);
    } on Object {
      editor.error = 'Could not save the card. Try again.';
    }
  }

  void _addTask(String title, {String description = '', String? spec}) {
    final project = _project;
    project.tasks = project.board.add(
      title,
      description: description,
      spec: spec,
    );
    project.taskCursor = project.tasks.last.id;
    _notice = 'Added #${project.taskCursor} to Backlog';
  }

  void _addTaskCommand(String title) {
    try {
      _addTask(title);
      _focus(_Panel.board);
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

  void _linkTask(String input) {
    final task = _selectedTask;
    if (task == null) {
      _notice = 'Select a card in Board first';
      return;
    }
    if (input.isEmpty) {
      _prepare('/task-spec ');
      return;
    }
    final spec = workspaceSpecPath(_project.root, input);
    if (spec == null) {
      _notice = 'Choose a Markdown file inside the project';
      return;
    }
    try {
      _project.tasks = _project.board.link(task.id, spec);
      _notice = 'Linked $spec to #${task.id}';
      _focus(_Panel.board);
    } on FileSystemException {
      _notice = 'Could not save the task specification';
    }
  }

  Future<void> _runTask() async {
    final project = _project;
    final task = _selectedTask;
    if (task == null) {
      _notice = 'Select a card to run';
      return;
    }
    if (project.selectedAgent == null) {
      _notice = 'Choose an agent in Agents to run this card';
      return;
    }
    if (project.agentRunning) {
      _notice = 'Stop the active turn before starting a card';
      return;
    }
    project
      ..developmentSession = null
      ..conversation.clear();
    _focus(_Panel.composer);
    await _sendToAgent(project, 'Task #${task.id} · ${task.title}', task: task);
  }

  void _runWorkflow(String value) {
    if (value.isEmpty) {
      _show(
        'Development workflow',
        [
          for (final stage in HarpyWorkflowStage.values)
            '/workflow ${stage.name} <request> · ${stage.description}',
          '',
          'Stages use the current candidate. Use /new for a separate change.',
        ].join('\n'),
      );
      return;
    }
    final separator = value.indexOf(' ');
    final name = separator < 0 ? value : value.substring(0, separator);
    final stage = HarpyWorkflowStage.values
        .where((stage) => stage.name == name)
        .firstOrNull;
    if (stage == null) {
      _notice = 'Unknown stage. Use /workflow to see available stages.';
    } else if (separator < 0) {
      _prepare('/workflow $name ');
    } else if (_project.selectedAgent == null) {
      _prepare('/workflow $value');
      _notice = 'Choose an agent in Agents to start this stage';
    } else {
      unawaited(
        _sendToAgent(
          _project,
          value.substring(separator + 1).trimLeft(),
          stage: stage,
        ),
      );
    }
  }

  Future<void> _sendToAgent(
    _Project project,
    String prompt, {
    WorkspaceTask? task,
    HarpyWorkflowStage? stage,
  }) async {
    final agent = _agents[project.selectedAgent!];
    final input = stage == null ? prompt : '/workflow ${stage.name} $prompt';
    if (!agent.installed) {
      _clearPreview();
      project
        ..turnResult = _TurnResult.failed
        ..conversationScroll = 0;
      _logTurn(project, input, role: _ChatRole.user);
      _logTurn(project, 'Error · ${agent.name} is unavailable on PATH.');
      _notice = 'Turn failed · see session output';
      return;
    }
    if (project.agentRunning || project.candidateActionRunning) {
      project.composer = _TextInput(input);
      _notice = project.agentRunning
          ? 'An agent turn is running. Use /stop to cancel it.'
          : 'A candidate action is running.';
      return;
    }

    final previousSession = project.developmentSession;
    if (previousSession != null &&
        (previousSession.executable != agent.executable ||
            !Directory(previousSession.directory).existsSync())) {
      project.developmentSession = null;
    }
    project
      ..draft = ''
      ..agentRunning = true
      ..turnResult = null
      ..conversationScroll = 0
      ..agentActivity = 'Waiting for reply'
      ..cancelRequested = false;
    project.agentClock
      ..reset()
      ..start();
    _activityTimer ??= Timer.periodic(const Duration(milliseconds: 180), (_) {
      if (_project.agentRunning) _draw();
    });
    _clearPreview();
    _notice = 'Starting ${agent.name} turn';
    _logTurn(project, input, role: _ChatRole.user);
    var outcome = _TurnResult.failed;
    RandomAccessFile? candidateLock;
    WorkspaceControl? workspaceControl;
    try {
      final source = project.candidateSource ?? project;
      final integrations = readWorkspaceIntegrations(
        source.root,
        source.settings.read(),
      );
      final enabled = integrations.where((item) => item.enabled).toList();
      final harpySkills = enabled
          .where((item) => item.bundled && !item.isMcp)
          .toList();
      if (stage != null &&
          !harpySkills.any((item) => item.name == stage.skill)) {
        project.composer = _TextInput(input);
        throw FormatException(
          'Enable ${stage.skill} in /integrations to use this stage.',
        );
      }
      final localSkills = enabled
          .where((item) => !item.bundled && !item.isMcp)
          .toList();
      if (localSkills.fold(0, (size, item) => size + item.content!.length) >
          128 * 1024) {
        throw const FormatException(
          'Enabled project skills exceed the context limit. Disable unused skills in /integrations.',
        );
      }
      final session = project.developmentSession ??=
          await _createDevelopmentSession(project, agent.executable, task?.id);
      candidateLock = project.candidates.lock(session.candidateId);
      final record = _candidateRecord(project, session.candidateId);
      if (record.applied) {
        project.developmentSession = null;
        throw const FormatException(
          'Candidate already applied. Submit again to start a new candidate.',
        );
      }
      final git = await _candidateGit(project, record);
      await git.validateWorktree(session.directory);
      if (project.cancelRequested) return;
      if (identical(project, _project)) {
        _notice = '${agent.name} running · ${session.name}';
        _draw();
      }
      final spec = task?.spec;
      if (spec != null && workspaceSpecPath(session.directory, spec) == null) {
        throw const FormatException(
          'Commit the linked specification before running this card.',
        );
      }
      final requestedSkill = stage?.skill ?? source.selectedSkill;
      final pinned = harpySkills
          .where((item) => item.name == requestedSkill)
          .firstOrNull;
      final companionNames = {
        if (task != null && agent.executable == 'codex') 'critical-review-loop',
        if (stage == HarpyWorkflowStage.implement ||
            task != null && agent.executable == 'codex')
          'code-review',
      };
      final supplemental = harpySkills.where(
        (item) => item != pinned && companionNames.contains(item.name),
      );
      final useHarpyMcp = enabled.any((item) => item.id == 'mcp:harpy');
      final readOnly = stage?.readOnly ?? false;
      if (useHarpyMcp) {
        try {
          workspaceControl = await WorkspaceControl.start(
            (arguments) =>
                _agentWorkspace(project, source, session, readOnly, arguments),
          );
        } on SocketException {
          _logTurn(
            project,
            'Harpy workspace controls are unavailable. The MCP guidance tools are still available.',
          );
        }
      }
      final context = [
        harpyWorkflow,
        if (stage != null) ...[
          'Development stage: ${stage.name} · ${stage.description}.',
          'Apply this stage to the current request. Move to another stage only when requested.',
          'Candidate comparison base: ${record.base}.',
          if (stage.readOnly) 'Keep the checkout unchanged and report in chat.',
        ],
        if (harpySkills.isNotEmpty)
          harpySkillCatalogFor(harpySkills.map((item) => item.name)),
        if (pinned != null) ...[
          'Selected Harpy workflow · ${pinned.name}',
          'Installed skill manifest: ${jsonEncode(bundledSkillManifest(pinned.name, version))}',
          pinned.content!,
        ],
        for (final skill in supplemental) skill.content!,
        if (!useHarpyMcp && (pinned == null || stage != null))
          for (final skill in harpySkills)
            if (skill != pinned && !companionNames.contains(skill.name))
              skill.content!,
        if (useHarpyMcp && harpySkills.isNotEmpty)
          'Use the supplied workflows directly. Load other relevant enabled workflows with harpy_skill as needed for brainstorming, planning, implementation, or review.',
        for (final skill in localSkills) ...[
          'Enabled project skill · ${skill.name} (${skill.source})',
          skill.content!,
        ],
        'Answer questions about how to perform a change with concrete steps first. Inspect existing code only where its conventions affect the answer. Make changes when requested.',
        'Candidate metadata: ${jsonEncode(harpyProjectFacts(session.directory))}',
        if (useHarpyMcp)
          'Use the local harpy MCP tools for framework and workspace guidance when useful.',
        if (workspaceControl != null)
          if (readOnly)
            'Use harpy_workspace to inspect the board, integrations, and candidate status.'
          else ...[
            'Use harpy_workspace for requested board changes and project state. Save cards in one batch with board_save. Each card can link a Markdown spec from this candidate or the project.',
            'Use harpy_workspace for integration, skill, and candidate requests. Pending requests are reviewed by the operator through /agent-action. Report pending actions as pending.',
          ],
        if (agent.executable != 'codex')
          'This profile uses the supplied context and any enabled Harpy MCP tools. Shell and file tools are disabled.',
        '',
        'User request:',
        prompt,
        if (task != null && task.description.isNotEmpty) ...[
          '',
          'Card description:',
          task.description,
        ],
        if (spec != null) ...[
          '',
          'Specification from committed HEAD ($spec):',
          workspaceFilePreview(session.directory, spec),
        ],
        if (project.attachments.isNotEmpty) ...[
          '',
          'Files selected in Harpy:',
          for (final file in project.attachments) '- $file',
        ],
      ].join('\n');
      final status = await session.send(
        context,
        integrations: integrations,
        readOnly: readOnly,
        workspaceControl: workspaceControl,
        onMessage: (message) => _logTurn(project, message),
        onReply: (message) {
          project.agentActivity = 'Preparing response';
          _logTurn(
            project,
            message,
            role: _ChatRole.agent,
            directory: session.directory,
          );
        },
        onActivity: (activity) {
          project.agentActivity = activity;
          if (identical(project, _project)) _draw();
        },
      );
      if (status == 0) outcome = _TurnResult.finished;
      if (identical(project, _project) && !project.cancelRequested) {
        _notice = source.workspaceApproval != null
            ? 'Agent request · /agent-action to review'
            : status == 0
            ? 'Turn finished · /candidate opens changes'
            : 'Turn failed · see session output';
      }
    } on ProcessException {
      _logTurn(project, 'Error · Could not start ${agent.name}. Check PATH.');
      if (identical(project, _project)) {
        _notice = 'Turn failed · see session output';
      }
    } on FormatException catch (error) {
      _logTurn(project, 'Error · ${error.message}');
      if (identical(project, _project)) {
        _notice = 'Turn failed · see session output';
      }
    } on FileSystemException {
      _logTurn(project, 'Error · Could not access the provider workspace.');
      if (identical(project, _project)) {
        _notice = 'Turn failed · see session output';
      }
    } finally {
      workspaceControl?.close();
      candidateLock?.closeSync();
      project.agentRunning = false;
      project.agentClock.stop();
      project.turnResult = project.cancelRequested
          ? _TurnResult.cancelled
          : outcome;
      if (task != null) {
        try {
          project.tasks = project.board.recordOutcome(
            task,
            switch (project.turnResult!) {
              _TurnResult.finished => 'Reply received · review pending',
              _TurnResult.failed => 'Turn failed',
              _TurnResult.cancelled => 'Turn cancelled',
            },
          );
        } on FileSystemException {
          _logTurn(project, 'Could not save the turn outcome to the board.');
        }
      }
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

  void _logTurn(
    _Project project,
    String text, {
    _ChatRole role = _ChatRole.system,
    String? directory,
  }) {
    if (project.conversation.length == 180) project.conversation.removeAt(0);
    project.conversation.add((
      role: role,
      text: text,
      markdown: role == _ChatRole.agent ? _parseMarkdown(text) : null,
      directory: directory,
    ));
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

  void _openCheckLog(int index) {
    _focus(_Panel.checks);
    _project.checkIndex = index;
    _project.checksLogOpen = _project.checkResult(index) != null;
    _project.checksOffset = 0;
  }

  void _activateChecks() {
    final project = _project;
    if (project.verification case final verification?) {
      if (project.checksCancelled) return;
      project
        ..checksCancelled = true
        ..cancelledCheck = project.runningCheck;
      verification.cancel();
      _notice = 'Stopping local checks';
    } else {
      unawaited(_verify(project));
    }
  }

  Future<List<LocalCheck>?> _verify(
    _Project project, {
    String? directory,
    String? candidateCommit,
    Future<void> Function()? checkRevision,
  }) async {
    if (project.verification != null) {
      _notice = 'Local checks are already running';
      return null;
    }
    if (candidateCommit == null && project.candidateActionRunning) {
      _notice = 'A candidate action is running.';
      return null;
    }
    if (candidateCommit == null &&
        (project.candidateSource != null ||
            isManagedCandidateCheckout(project.root))) {
      _notice = 'Review this checkout and run /candidate verify.';
      _draw();
      return null;
    }
    _focus(_Panel.checks);
    final verification = LocalVerification(
      directory ?? project.root,
      isolateCandidate: candidateCommit != null,
    );
    final results = <LocalCheck>[];
    project
      ..verification = verification
      ..checkCandidateCommit = candidateCommit
      ..checks = results
      ..checkIndex = 0
      ..checksLogOpen = false
      ..checksOffset = 0
      ..checksCancelled = false
      ..cancelledCheck = null;
    try {
      if (candidateCommit != null) {
        if (identical(project, _project)) {
          _notice = 'Resolving candidate dependencies from the local cache';
          _draw();
        }
        final setup = await verification.prepare();
        if (project.checksCancelled || _closed.isCompleted) return null;
        if (setup.exitCode != 0) {
          project.checks = null;
          if (!_closed.isCompleted && identical(project, _project)) {
            _show('Candidate dependencies', formatLocalChecks([setup]));
            _notice = 'Candidate dependency setup failed';
          }
          return [setup];
        }
        await checkRevision?.call();
      }
      await verification.run(
        onStart: (command) {
          project.runningCheck = command;
          if (identical(project, _project)) {
            _notice = 'Running $command';
            _draw();
          }
        },
        onResult: results.add,
      );
      if (project.checksCancelled || _closed.isCompleted) {
        if (candidateCommit == null && _stillViewing(project)) {
          _notice = 'Local checks cancelled';
        }
        return null;
      }
      await checkRevision?.call();
      if (project.checksCancelled || _closed.isCompleted) return null;
      if (!project.checksLogOpen) {
        final failed = results.indexWhere((result) => result.exitCode != 0);
        if (failed >= 0) project.checkIndex = failed;
      }
      if (candidateCommit == null && _stillViewing(project)) {
        _notice = 'Local checks ${_checksOutcome(project)}';
      }
      return results;
    } on FormatException {
      project.checks = null;
      rethrow;
    } finally {
      project
        ..verification = null
        ..runningCheck = null;
      try {
        verification.close();
      } finally {
        _draw();
      }
    }
  }

  String _checksOutcome(_Project project) {
    if (project.checksCancelled) return 'cancelled';
    final checks = project.checks;
    if (checks == null) return 'not run';
    return localChecksPassed(checks) ? 'passed' : 'failed';
  }

  void _chooseAgent(int index) {
    final project = _project;
    if (project.agentRunning) {
      _notice = 'Stop the active turn before switching profiles';
      return;
    }
    project.agentCursor = index;
    if (index == 0) {
      _project.selectedAgent = null;
      _notice = 'Local mode · /verify runs checks';
      _saveSetting(_project, 'agent', null);
      return;
    }
    final agent = _agents[index - 1];
    if (agent.installed) {
      final previousSession = project.developmentSession;
      if (previousSession != null &&
          (previousSession.executable != agent.executable ||
              !Directory(previousSession.directory).existsSync())) {
        project
          ..developmentSession = null
          ..conversation.clear()
          ..conversationScroll = 0
          ..turnResult = null;
      }
      project.selectedAgent = index - 1;
      _notice = 'Selected ${agent.name} for this workspace';
      _saveSetting(_project, 'agent', agent.executable);
    } else {
      _notice = '${agent.executable} is not available on PATH';
    }
  }

  static const _commandGroups = {
    'Workspace': [
      (_SlashCommand.project, '', 'Switch workspace'),
      (_SlashCommand.project, '<directory>', 'Register a workspace'),
      (_SlashCommand.worktrees, '', 'List linked worktrees'),
      (_SlashCommand.integrations, '', 'Manage project skills and MCP'),
      (_SlashCommand.find, '<name>', 'Search project files'),
      (_SlashCommand.files, '', 'Open project files'),
      (_SlashCommand.git, '', 'Open Git changes'),
      (_SlashCommand.refresh, '', 'Refresh the workspace'),
    ],
    'Chat and agents': [
      (_SlashCommand.agents, '', 'Choose an agent profile'),
      (_SlashCommand.links, '[number]', 'List or open chat links'),
      (_SlashCommand.skill, '', 'List workflows'),
      (_SlashCommand.skill, '<name|auto>', 'Select a workflow'),
      (_SlashCommand.workflow, '', 'List development stages'),
      (_SlashCommand.workflow, '<stage> <request>', 'Run a development stage'),
      (_SlashCommand.agentAction, '', 'Review an agent request'),
      (_SlashCommand.stop, '', 'Stop the active turn'),
      (_SlashCommand.candidate, '', 'Open the latest candidate'),
      (
        _SlashCommand.candidate,
        '<action> [ID]',
        'List, review, verify, apply, or discard a candidate',
      ),
      (_SlashCommand.newSession, '', 'Start a new session'),
      (_SlashCommand.draft, '', 'Edit the local draft'),
      (_SlashCommand.clear, '', 'Clear the local draft'),
    ],
    'Board and checks': [
      (_SlashCommand.board, '', 'Open the task board'),
      (_SlashCommand.add, '<title>', 'Add a task'),
      (_SlashCommand.taskSpec, '<path>', 'Link a Markdown spec'),
      (_SlashCommand.taskRun, '', 'Run the selected task'),
      (_SlashCommand.verify, '', 'Run local checks'),
      (_SlashCommand.checks, '', 'Open Checks'),
      (_SlashCommand.runs, '', 'List verified runs'),
      (_SlashCommand.runs, '<id>', 'Inspect run evidence'),
    ],
    'Database': [
      (_SlashCommand.db, '', 'Open the database inspector'),
      (_SlashCommand.connect, '<engine> <source>', 'Connect to a database'),
      (_SlashCommand.forgetDb, '<path|ENV>', 'Forget a saved connection'),
    ],
    'Help and exit': [(_SlashCommand.quit, '', 'Quit Harpy')],
  };

  List<_Command> get _filteredCommands {
    final query = _paletteQuery.trim().toLowerCase();
    return [
      for (final entry in _commandGroups.entries)
        for (final (command, arguments, description) in entry.value)
          if ('${command.text} $arguments $description ${entry.key}'
              .toLowerCase()
              .contains(query))
            (
              group: entry.key,
              syntax: arguments.isEmpty
                  ? command.text
                  : '${command.text} $arguments',
              description: description,
              run: () {
                if (arguments.isEmpty) {
                  unawaited(_command(command.text).whenComplete(_draw));
                } else {
                  _prepare('${command.text} ');
                }
              },
            ),
      for (final (syntax, description, action) in [
        ('Chat', 'Open Chat', () => _focus(_Panel.composer)),
        ('Query', 'Open the query editor', () => _focus(_Panel.query)),
        ('Ctrl-G', 'Show keyboard shortcuts', () => _helpOpen = true),
      ])
        if ('$syntax $description'.toLowerCase().contains(query))
          (
            group: 'Views and shortcuts',
            syntax: syntax,
            description: description,
            run: action,
          ),
    ];
  }

  void _runPaletteCommand(_Command command) {
    _paletteOpen = false;
    command.run();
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
        _paletteCursor = (_paletteCursor + step).clamp(
          0,
          max(0, options.length - 1),
        );
      case '\r':
      case '\n':
        if (options.isNotEmpty) {
          _runPaletteCommand(
            options[_paletteCursor.clamp(0, options.length - 1)],
          );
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

  void _openPalette() {
    _helpOpen = false;
    _paletteOpen = true;
    _paletteQuery = '';
    _paletteCursor = 0;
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
        final delta = button == 64 ? -3 : 3;
        if (_paletteOpen) {
          _paletteCursor = (_paletteCursor + delta).clamp(
            0,
            max(0, _filteredCommands.length - 1),
          );
        } else if (hit.panel case final panel?) {
          _focus(panel);
          _move(delta);
        }
      }
      return;
    }
  }

  void _showRunEvidence(String id) {
    try {
      final store = RunStore();
      try {
        if (id.isEmpty) {
          final records = store.list(_project.root);
          _show(
            'Verified runs',
            records.isEmpty
                ? 'No verified runs recorded for this workspace.'
                : [
                    'Use /runs <id> to view evidence.',
                    for (final record in records)
                      "${record['run']}  ${record['outcome'] ?? 'pending'}  ${record['verdict'] ?? ''}",
                  ].join('\n'),
          );
        } else {
          final record = store.inspect(_project.root, id);
          _show(
            'Run evidence',
            record == null
                ? 'Run unavailable in this workspace.'
                : const JsonEncoder.withIndent('  ').convert(record),
          );
        }
      } finally {
        store.close();
      }
    } on Object {
      _notice = 'Unable to open verified run evidence';
    }
  }
}
