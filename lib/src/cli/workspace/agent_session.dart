import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// A process-backed development session in a separate Git worktree.
class DevelopmentSession {
  /// Embeds the worktree produced for this session.
  DevelopmentSession._(this.directory);

  /// Absolute path to the candidate workspace.
  final String directory;

  Process? _process;
  String? _sessionId;
  bool _cancelled = false;

  /// Creates a detached candidate from the selected project's HEAD.
  static Future<DevelopmentSession> create(String root) async {
    final candidate = await Directory.systemTemp.createTemp('harpy-worktree-');
    final result = await Process.run('git', [
      '-c',
      'core.hooksPath=${Platform.isWindows ? 'NUL' : '/dev/null'}',
      '-c',
      'core.fsmonitor=false',
      '-C',
      root,
      'worktree',
      'add',
      '--detach',
      candidate.path,
      'HEAD',
    ]);
    if (result.exitCode != 0) {
      if (candidate.listSync().isEmpty) await candidate.delete();
      throw const FormatException(
          'Could not create a candidate from the current commit.');
    }
    return DevelopmentSession._(candidate.resolveSymbolicLinksSync());
  }

  /// Requests termination of the running turn.
  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  /// Starts or continues a native provider session with a prompt on stdin.
  Future<int> send(
    String prompt, {
    required void Function(String message) onMessage,
    required void Function(String message) onReply,
  }) async {
    if (_process != null) throw StateError('A turn is already running.');
    _cancelled = false;
    final session = _sessionId;
    final process = await Process.start(
      'codex',
      [
        'exec',
        if (session != null) 'resume',
        '--ignore-user-config',
        '--json',
        '-c',
        'approval_policy="never"',
        '-c',
        'sandbox_mode="workspace-write"',
        '-c',
        'sandbox_workspace_write.writable_roots=[]',
        '-c',
        'sandbox_workspace_write.network_access=false',
        '-c',
        'sandbox_workspace_write.exclude_slash_tmp=true',
        '-c',
        'sandbox_workspace_write.exclude_tmpdir_env_var=true',
        if (session != null) session,
        '-',
      ],
      workingDirectory: directory,
      includeParentEnvironment: false,
      environment: {
        for (final entry in Platform.environment.entries)
          if (_agentEnvironment.contains(entry.key)) entry.key: entry.value,
      },
    );
    _process = process;
    if (_cancelled) process.kill();
    final diagnostics = <String>[];
    final stderr = _lines(process.stderr).forEach((line) {
      if (line.trim().isNotEmpty && diagnostics.length < 8) {
        diagnostics.add(_redact(line));
      }
    });
    final stdout = _lines(process.stdout).forEach((line) {
      _readEvent(line, onMessage, onReply);
    });
    try {
      if (!_cancelled) {
        process.stdin.write(prompt);
      }
      try {
        await process.stdin.close();
      } on IOException {
        // The executable may fail before it starts reading stdin.
      }
      await Future.wait([stdout, stderr]);
      final status = await process.exitCode;
      if (_cancelled) {
        onMessage('Turn cancelled.');
      } else if (status != 0) {
        diagnostics.forEach(onMessage);
        onMessage('Agent exited with status $status.');
      }
      return status;
    } finally {
      _process = null;
    }
  }

  void _readEvent(
    String line,
    void Function(String) onMessage,
    void Function(String) onReply,
  ) {
    Object? event;
    try {
      event = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (event is! Map<String, dynamic>) return;
    switch (event['type']) {
      case 'thread.started':
        final id = event['thread_id'];
        if (id is String &&
            RegExp(r'^[a-fA-F0-9][a-fA-F0-9-]{15,63}$').hasMatch(id)) {
          _sessionId = id;
        }
      case 'item.started':
        final item = event['item'];
        if (item is Map<String, dynamic> &&
            item['type'] == 'command_execution') {
          onMessage('Running a command in the candidate workspace…');
        }
      case 'item.completed':
        final item = event['item'];
        if (item is! Map<String, dynamic>) return;
        if (item['type'] == 'agent_message') {
          if (item['text'] case final String text when text.trim().isNotEmpty) {
            onReply(_redact(text));
          }
        } else if (item['type'] == 'command_execution') {
          final status = item['exit_code'];
          if (status is int) onMessage('Command exited with status $status.');
        } else if (item['type'] == 'file_change') {
          onMessage('Agent updated the candidate workspace.');
        }
      case 'error':
        if (event['message'] case final String message) {
          onMessage(_redact(message));
        }
      case 'turn.failed':
        final detail = event['error'];
        if (detail is Map<String, dynamic>) {
          if (detail['message'] case final String message) {
            onMessage(_redact(message));
          }
        }
    }
  }

  /// Returns a short name for the candidate.
  String get name => path.basename(directory);
}

const _agentEnvironment = {
  'PATH',
  'HOME',
  'USERPROFILE',
  'CODEX_HOME',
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
  final value = message.replaceAll(
    RegExp('bearer [A-Za-z0-9_.+/=-]+|sk-[A-Za-z0-9_-]{12,}',
        caseSensitive: false),
    '[redacted]',
  );
  return value.length > 4000 ? '${value.substring(0, 4000)}…' : value;
}
