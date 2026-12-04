import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:harpy/src/cli/workspace/workspace_control.dart';
import 'package:harpy/src/cli/workspace/workspace_integrations.dart';
import 'package:path/path.dart' as path;

/// A process-backed development session in a separate Git worktree.
class DevelopmentSession {
  /// Opens a session in a candidate worktree created by Harpy.
  DevelopmentSession(
    this.directory,
    this.executable,
    this.candidateId,
    this.version,
  );

  /// Absolute path to the candidate workspace.
  final String directory;

  /// Provider executable pinned to this session.
  final String executable;

  /// Persistent identity of this candidate.
  final String candidateId;

  /// Harpy version reported by the bundled development MCP server.
  final String version;

  Process? _process;
  String? _sessionId;
  String? _integrationRevision;
  bool _cancelled = false;
  Completer<int>? _interrupted;

  /// Requests termination of the running turn.
  void cancel() {
    _cancelled = true;
    final interrupted = _interrupted;
    if (interrupted != null && !interrupted.isCompleted) {
      interrupted.complete(130);
    }
  }

  /// Starts or continues a native provider session with a prompt on stdin.
  Future<int> send(
    String prompt, {
    required List<WorkspaceIntegration> integrations,
    required void Function(String message) onMessage,
    required void Function(String message) onReply,
    required void Function(String activity) onActivity,
    bool readOnly = false,
    WorkspaceControl? workspaceControl,
  }) async {
    if (_process != null) throw StateError('A turn is already running.');
    _cancelled = false;
    final revision = jsonEncode([
      for (final item in integrations.where((item) => item.enabled))
        [item.id, item.preference],
    ]);
    // A native conversation must not retain context for a disabled skill.
    if (_integrationRevision != revision) _sessionId = null;
    _integrationRevision = revision;
    final config = executable == 'mimo' || executable == 'opencode'
        ? Directory.systemTemp.createTempSync('harpy-provider-config-')
        : null;
    try {
      return await _send(
        prompt,
        config,
        integrations,
        readOnly,
        workspaceControl,
        onMessage,
        onReply,
        onActivity,
      );
    } finally {
      if (config != null) config.deleteSync(recursive: true);
    }
  }

  Future<int> _send(
    String prompt,
    Directory? config,
    List<WorkspaceIntegration> integrations,
    bool readOnly,
    WorkspaceControl? workspaceControl,
    void Function(String) onMessage,
    void Function(String) onReply,
    void Function(String) onActivity,
  ) async {
    final harpy = await _harpyMcp(integrations, workspaceControl);
    final process = await Process.start(
      executable,
      _arguments(integrations, readOnly: readOnly, harpy: harpy),
      workingDirectory: directory,
      includeParentEnvironment: false,
      environment: {
        for (final entry in Platform.environment.entries)
          if (_agentEnvironment.contains(entry.key) ||
              (executable == 'claude' && entry.key == 'ANTHROPIC_API_KEY'))
            entry.key: entry.value,
        ..._providerEnvironment(harpy),
        if (config != null) 'XDG_CONFIG_HOME': config.path,
      },
    );
    _process = process;
    final interrupted = _interrupted = Completer<int>();
    if (_cancelled) interrupted.complete(130);
    final diagnostics = <String>[];
    var failed = false;
    var replied = false;
    var exited = false;
    Timer? deadline;

    final idleTimeout = _idleTimeout();
    void resetDeadline() {
      if (interrupted.isCompleted) return;
      deadline?.cancel();
      deadline = Timer(idleTimeout, () => interrupted.complete(124));
    }

    final stderr = _lines(process.stderr).listen((line) {
      if (line.trim().isNotEmpty && diagnostics.length < 8) {
        diagnostics.add(_redact(line));
      }
    });
    final stdout = _lines(process.stdout).listen((line) {
      if (_readEvent(
        line,
        onMessage,
        (message) {
          replied = true;
          resetDeadline();
          onReply(message);
        },
        (activity, {required progress}) {
          if (progress) resetDeadline();
          onActivity(activity);
        },
      )) {
        failed = true;
        if (!interrupted.isCompleted) {
          interrupted.complete(1);
        }
      }
    });

    try {
      resetDeadline();
      final exit = process.exitCode.then((status) {
        exited = true;
        return status;
      });
      final completed = Future.wait<void>([
        stdout.asFuture<void>(),
        stderr.asFuture<void>(),
        _writePrompt(process, prompt),
      ]).then((_) => exit);
      final status = await Future.any([interrupted.future, completed]);
      if (_cancelled) {
        onMessage('Turn cancelled.');
      } else if (interrupted.isCompleted && status == 124) {
        onMessage(
          'Error · $_providerName stopped responding.\n'
          'No reply or progress for ${idleTimeout.inSeconds}s.',
        );
        if (diagnostics.isNotEmpty) {
          onMessage(_describeFailure(diagnostics.join('\n')));
        }
      } else if (status != 0 || failed || !replied) {
        if (!failed) {
          final diagnosis = diagnostics.join('\n');
          onMessage(
            _describeFailure(
              diagnosis.isNotEmpty ? diagnosis : null,
              status: status != 0 ? status : null,
            ),
          );
        }
        return status == 0 ? 1 : status;
      }
      return status;
    } finally {
      deadline?.cancel();
      if (!exited) process.kill(ProcessSignal.sigkill);
      await Future.wait([stdout.cancel(), stderr.cancel()]);
      _interrupted = null;
      _process = null;
    }
  }

  Future<void> _writePrompt(Process process, String prompt) async {
    try {
      if (!_cancelled) process.stdin.write(prompt);
      await process.stdin.close();
    } on IOException {
      // A provider can exit before reading the prompt.
    }
  }

  Duration _idleTimeout() {
    final env = Platform.environment;
    final override =
        env['HARPY_AGENT_IDLE_TIMEOUT_SECONDS'] ??
        (executable == 'opencode'
            ? env['HARPY_OPENCODE_IDLE_TIMEOUT_SECONDS']
            : null);
    final seconds = int.tryParse(override ?? '');
    return Duration(seconds: seconds != null && seconds > 0 ? seconds : 300);
  }

  String get _providerName => switch (executable) {
    'codex' => 'Codex',
    'mimo' => 'MiMo Code',
    'opencode' => 'OpenCode',
    'claude' => 'Claude Code',
    _ => executable,
  };

  String _describeFailure(String? detail, {int? status}) {
    final message = detail == null ? '' : _redact(detail).trim();
    final text = message.toLowerCase();
    final config =
        text.contains('configuration is invalid') ||
        text.contains('invalid configuration');
    final description = switch (text) {
      _ when config => 'The provider rejected its configuration.',
      _
          when RegExp(
            r'free usage|quota|rate[- ]limit|too many requests|\b429\b',
          ).hasMatch(text) =>
        'Usage limit reached. Check the selected model and provider limits.',
      _
          when RegExp(
            r'invalid api key|missing api key|unauthorized|unauthenticated|not logged in|authentication[_ ](?:failed|error)|\b401\b',
          ).hasMatch(text) =>
        'Authentication failed. Check your provider login or API key.',
      _ when RegExp(r'forbidden|permission denied|\b403\b').hasMatch(text) =>
        'Access denied. Check provider or workspace permissions.',
      _
          when RegExp(
            'model[_ ]not[_ ]found|unknown model|no model configured',
          ).hasMatch(text) =>
        'The configured model is unavailable.',
      _
          when RegExp(
            'econnrefused|etimedout|enotfound|failed to connect|connection reset|network error',
          ).hasMatch(text) =>
        'Connection failed. Check provider availability and your connection.',
      _ => '',
    };
    final fallback = status == null
        ? 'Turn ended without a reply.'
        : 'Exited with status $status.';
    final summary = description.isNotEmpty
        ? description
        : (message.isNotEmpty ? message : fallback);
    final includeDetail =
        !config && description.isNotEmpty && message.isNotEmpty;
    return 'Error · $_providerName · $summary'
        '${includeDetail ? '\n$message' : ''}'
        '${status != null && message.isNotEmpty ? '\nProcess exited with status $status.' : ''}';
  }

  List<String> _arguments(
    List<WorkspaceIntegration> integrations, {
    required bool readOnly,
    required _HarpyMcp? harpy,
  }) {
    final session = _sessionId;
    final model = switch (executable) {
      'mimo' => Platform.environment['HARPY_MIMO_MODEL'],
      'opencode' => Platform.environment['HARPY_OPENCODE_MODEL'],
      _ => null,
    };
    return switch (executable) {
      'codex' => [
        'exec',
        if (session != null) 'resume',
        '--ignore-user-config',
        '--json',
        '-c',
        'approval_policy="never"',
        '-c',
        'sandbox_mode="${readOnly ? 'read-only' : 'workspace-write'}"',
        '-c',
        'sandbox_workspace_write.writable_roots=[]',
        '-c',
        'sandbox_workspace_write.network_access=false',
        '-c',
        'sandbox_workspace_write.exclude_slash_tmp=true',
        '-c',
        'sandbox_workspace_write.exclude_tmpdir_env_var=true',
        ..._codexIntegrations(
          integrations,
          allowProjectMcp: !readOnly,
          harpy: harpy,
        ),
        if (session != null) session,
        '-',
      ],
      'claude' => [
        '--bare',
        '--print',
        '--verbose',
        '--output-format',
        'stream-json',
        '--strict-mcp-config',
        '--permission-mode',
        'dontAsk',
        '--tools',
        '',
        if (harpy != null) ...[
          '--mcp-config',
          jsonEncode({
            'mcpServers': {
              'harpy': {
                'command': Platform.resolvedExecutable,
                'args': harpy.arguments,
                'env': harpy.environment,
              },
            },
          }),
          '--allowedTools',
          'mcp__harpy__*',
        ],
        if (session != null) ...['--resume', session],
      ],
      'mimo' || 'opencode' => [
        '--pure',
        'run',
        '--format',
        'json',
        '--title',
        'Harpy',
        '--agent',
        'build',
        if (model != null && model.isNotEmpty) ...['--model', model],
        if (session != null) ...['--session', session],
      ],
      _ => throw const FormatException('Unsupported development provider.'),
    };
  }

  List<String> _codexIntegrations(
    List<WorkspaceIntegration> integrations, {
    required bool allowProjectMcp,
    required _HarpyMcp? harpy,
  }) {
    final nativeSkills = workspaceSkillPaths(directory).map(
      (file) =>
          '{path=${jsonEncode(path.join(directory, file))},enabled=false}',
    );
    return [
      '-c',
      'skills.include_instructions=false',
      '-c',
      'skills.config=[${nativeSkills.join(',')}]',
      '-c',
      'mcp_servers.harpy.enabled=${harpy != null}',
      '-c',
      'mcp_servers.harpy.command=${jsonEncode(Platform.resolvedExecutable)}',
      if (harpy != null) ...[
        '-c',
        'mcp_servers.harpy.required=true',
        // Harpy enforces its own turn scope and operator confirmations.
        '-c',
        'mcp_servers.harpy.default_tools_approval_mode="approve"',
        '-c',
        'mcp_servers.harpy.args=${jsonEncode(harpy.arguments)}',
        for (final entry in harpy.environment.entries) ...[
          '-c',
          'mcp_servers.harpy.env.${entry.key}=${jsonEncode(entry.value)}',
        ],
      ],
      for (final item in integrations.where((item) => item.server != null)) ...[
        '-c',
        'mcp_servers.${item.name}.enabled=${item.enabled && allowProjectMcp}',
        if (item.enabled && allowProjectMcp)
          for (final option in item.server!.entries) ...[
            '-c',
            'mcp_servers.${item.name}.${option.key}=${jsonEncode(option.value)}',
          ]
        else ...[
          '-c',
          'mcp_servers.${item.name}.command=${jsonEncode(Platform.resolvedExecutable)}',
        ],
      ],
    ];
  }

  Future<_HarpyMcp?> _harpyMcp(
    List<WorkspaceIntegration> integrations,
    WorkspaceControl? workspaceControl,
  ) async {
    if (!integrations.any((item) => item.id == 'mcp:harpy' && item.enabled)) {
      return null;
    }
    final arguments = await _mcpArguments();
    if (arguments == null) return null;
    final names = integrations
        .where((item) => item.enabled && item.bundled && !item.isMcp)
        .map((item) => item.name);
    return (
      arguments: [
        ...arguments,
        '--skills=${names.join(',')}',
        if (workspaceControl != null)
          '--workspace-port=${workspaceControl.port}',
      ],
      environment: {
        if (workspaceControl != null)
          'HARPY_WORKSPACE_TOKEN': workspaceControl.token,
      },
    );
  }

  Future<List<String>?> _mcpArguments() async {
    final script = Platform.script;
    if (script.scheme != 'file') return null;
    final filename = script.toFilePath();
    final executable = Platform.resolvedExecutable;
    // On Linux the bundled launcher loads a companion AOT library as its script.
    if (filename == executable ||
        (Platform.isLinux &&
            path.basename(filename) ==
                'libdartaot${path.basename(executable)}.so')) {
      return ['mcp'];
    }
    try {
      if (FileSystemEntity.identicalSync(filename, executable)) return ['mcp'];
    } on FileSystemException {
      // Keep the script invocation when its file identity is unavailable.
    }
    final packages = Platform.packageConfig;
    if (packages != null && filename.endsWith('.dart')) {
      final entry = await Isolate.resolvePackageUri(
        Uri.parse('package:harpy/src/cli/development_mcp.dart'),
      );
      if (entry?.scheme == 'file') {
        return [
          '--packages=${Uri.base.resolve(packages).toFilePath()}',
          entry!.toFilePath(),
          version,
        ];
      }
    }
    return [
      if (packages != null)
        '--packages=${Uri.base.resolve(packages).toFilePath()}',
      filename,
      'mcp',
    ];
  }

  Map<String, String> _providerEnvironment(_HarpyMcp? harpy) {
    final prefix = switch (executable) {
      'mimo' => 'MIMOCODE',
      'opencode' => 'OPENCODE',
      _ => null,
    };
    if (prefix == null) return {};
    final permission = {'*': 'deny', if (harpy != null) 'harpy_*': 'allow'};
    return {
      '${prefix}_DISABLE_PROJECT_CONFIG': '1',
      '${prefix}_DISABLE_AUTOUPDATE': '1',
      '${prefix}_DISABLE_CLAUDE_CODE': '1',
      if (executable == 'mimo') ...{
        'MIMOCODE_DISABLE_INSTRUCTIONS': '1',
        // Expose the Harpy tools directly so the same allow rules apply.
        'MIMOCODE_CODEX_MODE': 'false',
        'MIMOCODE_MCP_TOOL_SEARCH': 'false',
      },
      '${prefix}_PERMISSION': jsonEncode(permission),
      '${prefix}_CONFIG_CONTENT': jsonEncode({
        'permission': permission,
        'agent': {
          'build': {'permission': permission},
        },
        if (harpy != null)
          'mcp': {
            'harpy': {
              'type': 'local',
              'command': [Platform.resolvedExecutable, ...harpy.arguments],
              'environment': harpy.environment,
            },
          },
      }),
    };
  }

  bool _readEvent(
    String line,
    void Function(String) onMessage,
    void Function(String) onReply,
    void Function(String, {required bool progress}) onActivity,
  ) {
    Object? event;
    try {
      event = jsonDecode(line);
    } on FormatException {
      return false;
    }
    if (event is! Map<String, dynamic>) return false;
    if (executable != 'codex') {
      return _readNativeEvent(event, onMessage, onReply, onActivity);
    }
    switch (event['type']) {
      case 'thread.started':
        _rememberSession(event['thread_id']);
      case 'item.started':
        final item = event['item'];
        final type = item is Map<String, dynamic> ? item['type'] : null;
        if (type == 'command_execution') {
          onActivity(
            'Running a command in the candidate workspace',
            progress: true,
          );
        } else if (type == 'mcp_tool_call') {
          onActivity('Using a workspace tool', progress: true);
        }
      case 'item.completed':
        final item = event['item'];
        if (item is! Map<String, dynamic>) return false;
        if (item['type'] == 'agent_message') {
          if (item['text'] case final String text when text.trim().isNotEmpty) {
            onReply(_redact(text));
          }
        } else if (item['type'] == 'command_execution') {
          final status = item['exit_code'];
          if (status is int && status != 0) {
            onMessage('Command exited with status $status.');
          }
          onActivity('Reviewing command result', progress: true);
        } else if (item['type'] == 'mcp_tool_call') {
          onActivity('Reviewing workspace tool result', progress: true);
        } else if (item['type'] == 'file_change') {
          onActivity('Updated candidate files', progress: true);
        }
      case 'error':
        final detail = event['message'];
        if (detail is String &&
            RegExp(
              r'^reconnecting\b|^retrying\b',
              caseSensitive: false,
            ).hasMatch(detail.trimLeft())) {
          onActivity('Reconnecting to provider', progress: false);
          return false;
        }
        onMessage(
          _describeFailure(
            detail is String ? detail : 'Provider reported an error.',
          ),
        );
        return true;
      case 'turn.failed':
        final detail = event['error'];
        final message = detail is Map<String, dynamic>
            ? detail['message']
            : null;
        onMessage(
          _describeFailure(
            message is String ? message : 'Provider reported a failed turn.',
          ),
        );
        return true;
    }
    return false;
  }

  bool _readNativeEvent(
    Map<String, dynamic> event,
    void Function(String) onMessage,
    void Function(String) onReply,
    void Function(String, {required bool progress}) onActivity,
  ) {
    _rememberSession(event['sessionID'] ?? event['session_id']);
    if (event['type'] == 'error' || event['is_error'] == true) {
      final error = event['error'];
      final data = error is Map<String, dynamic> ? error['data'] : null;
      final message = data is Map<String, dynamic> ? data['message'] : null;
      final result = message ?? event['result'];
      final errors = event['errors'];
      final failure = result is String
          ? result
          : (errors is List ? errors.whereType<String>().firstOrNull : null);
      final httpStatus = data is Map<String, dynamic>
          ? data['statusCode']
          : null;
      onMessage(
        _describeFailure(
          [
            if (httpStatus is int && httpStatus >= 400 && httpStatus <= 599)
              'HTTP $httpStatus',
            failure ?? 'Provider reported an error.',
          ].join(' · '),
        ),
      );
      return true;
    }
    if (event['type'] == 'step_start') {
      onActivity('Waiting for $_providerName model', progress: false);
    }
    final part = event['part'];
    final reply = switch (event['type']) {
      'text' when part is Map<String, dynamic> => part['text'],
      'result' => event['result'],
      _ => null,
    };
    if (reply is String && reply.trim().isNotEmpty) onReply(_redact(reply));
    return false;
  }

  void _rememberSession(Object? id) {
    if (id is String &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{15,99}$').hasMatch(id)) {
      _sessionId = id;
    }
  }

  /// Returns a short name for the candidate.
  String get name => path.basename(directory);
}

typedef _HarpyMcp = ({List<String> arguments, Map<String, String> environment});

const _agentEnvironment = {
  'PATH',
  'HOME',
  'USERPROFILE',
  'CODEX_HOME',
  'CLAUDE_CONFIG_DIR',
  'XDG_CONFIG_HOME',
  'XDG_DATA_HOME',
  'XDG_CACHE_HOME',
  'XDG_STATE_HOME',
  'TMPDIR',
  'TEMP',
  'LANG',
  'LC_ALL',
  'TERM',
  'SYSTEMROOT',
  'SSL_CERT_FILE',
  'SSL_CERT_DIR',
};

Stream<String> _lines(Stream<List<int>> source) => source
    .transform(const Utf8Decoder(allowMalformed: true))
    .transform(const LineSplitter());

String _redact(String message) {
  final key = Platform.environment['ANTHROPIC_API_KEY'];
  final safe = key == null || key.isEmpty
      ? message
      : message.replaceAll(key, '[redacted]');
  final plain = safe.replaceAll(RegExp(r'\x1b\[[0-?]*[ -/]*[@-~]'), '');
  final value = plain.replaceAll(
    RegExp(
      'bearer [A-Za-z0-9_.+/=-]+|sk-[A-Za-z0-9_-]{12,}',
      caseSensitive: false,
    ),
    '[redacted]',
  );
  return value.length > 4000 ? '${value.substring(0, 4000)}…' : value;
}
