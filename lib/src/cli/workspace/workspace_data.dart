import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/workspace/workspace_database.dart';
import 'package:path/path.dart' as path;

/// Single entry in the file browser.
typedef WorkspaceFile = ({String path, bool directory});

/// A Git porcelain status entry.
typedef WorkspaceChange = ({String path, String status});

/// Local repository state as observed by the workspace.
typedef WorkspaceGit = ({
  String branch,
  List<WorkspaceChange> changes,
  bool available,
});

const _excludedDirectories = {
  '.git',
  '.dart_tool',
  '.aws',
  '.ssh',
  'build',
  'node_modules',
};

/// Finds the checkout root or uses the selected directory for non-Git projects.
Future<String> workspaceRoot(String directory) async {
  final local = Directory(directory).resolveSymbolicLinksSync();
  final repository = await _git(local, ['rev-parse', '--show-toplevel']);
  return repository == null
      ? local
      : Directory(repository.trimRight()).resolveSymbolicLinksSync();
}

/// Lists immediate files for navigation, then sorts directories before files.
List<WorkspaceFile> workspaceFiles(String root, String directory) {
  final entries = <WorkspaceFile>[];
  try {
    final selected = Directory(path.join(root, directory));
    final actual = selected.resolveSymbolicLinksSync();
    if (actual != root &&
        (!path.isWithin(root, actual) ||
            _restrictedPath(path.relative(actual, from: root)))) {
      return entries;
    }
    for (final entity in selected.listSync(followLinks: false)) {
      if (entity is Link) continue;
      final name = path.basename(entity.path);
      if (_excludedDirectories.contains(name) || _restricted(name)) continue;
      entries.add((
        path: path.relative(entity.path, from: root),
        directory: entity is Directory,
      ));
    }
  } on FileSystemException {
    return entries;
  }

  entries.sort((first, second) {
    if (first.directory != second.directory) return first.directory ? -1 : 1;
    return first.path.toLowerCase().compareTo(second.path.toLowerCase());
  });
  return entries;
}

/// Finds a bounded set of paths without following symbolic links.
List<WorkspaceFile> findWorkspaceFiles(String root, String query) {
  final term = query.toLowerCase();
  return _scanWorkspaceFiles(
      root, (entry) => entry.path.toLowerCase().contains(term));
}

List<WorkspaceFile> _scanWorkspaceFiles(
  String root,
  bool Function(WorkspaceFile entry) include,
) {
  final matches = <WorkspaceFile>[];
  final pending = <String>['.'];
  var visited = 0;
  while (pending.isNotEmpty && visited < 4000 && matches.length < 200) {
    for (final entry in workspaceFiles(root, pending.removeLast())) {
      visited++;
      if (entry.directory) pending.add(entry.path);
      if (include(entry)) matches.add(entry);
      if (visited >= 4000 || matches.length >= 200) break;
    }
  }
  return matches;
}

/// Discovers local SQLite files without reading records.
List<WorkspaceFile> workspaceDatabases(String root) => _scanWorkspaceFiles(
      root,
      (entry) =>
          !entry.directory &&
          ['.sqlite', '.sqlite3', '.db']
              .contains(path.extension(entry.path).toLowerCase()),
    );

bool _restricted(String name) {
  final lower = name.toLowerCase();
  return lower == '.env' ||
      lower.startsWith('.env.') ||
      lower == '.netrc' ||
      lower == 'credentials' ||
      lower == 'secrets' ||
      lower.endsWith('.pem') ||
      lower.endsWith('.key') ||
      lower.endsWith('.p12');
}

bool _restrictedPath(String relative) => path.split(relative).any(
      (segment) =>
          _restricted(segment) || _excludedDirectories.contains(segment),
    );

String? _safeFile(String root, String relative) {
  try {
    final candidate = path.normalize(path.join(root, relative));
    if (!path.isWithin(root, candidate) || _restrictedPath(relative)) {
      return null;
    }
    final actual = File(candidate).resolveSymbolicLinksSync();
    if (!path.isWithin(root, actual) ||
        _restrictedPath(path.relative(actual, from: root))) {
      return null;
    }
    return actual;
  } on FileSystemException {
    return null;
  }
}

/// Resolves a Markdown specification within the workspace.
String? workspaceSpecPath(String root, String filename) {
  final relative = path.relative(path.join(root, filename), from: root);
  if (path.extension(relative).toLowerCase() != '.md') return null;
  final resolved = _safeFile(root, relative);
  return resolved != null && File(resolved).existsSync() ? relative : null;
}

/// Returns a bounded text preview for a file inside the workspace.
String workspaceFilePreview(String root, String relative,
    {bool numbered = true}) {
  final candidate = _safeFile(root, relative);
  if (candidate == null) return 'File is unavailable for preview.';
  try {
    final file = File(candidate).openSync();
    try {
      final bytes = file.readSync(20000);
      if (bytes.contains(0)) return 'Binary file';
      final contents = const Utf8Decoder(allowMalformed: true).convert(bytes);
      return [
        for (final (index, line)
            in const LineSplitter().convert(contents).indexed)
          if (numbered) '${(index + 1).toString().padLeft(4)}  $line' else line,
        if (file.lengthSync() > bytes.length) 'Preview truncated',
      ].join('\n');
    } finally {
      file.closeSync();
    }
  } on FileSystemException {
    return 'File is unavailable for preview.';
  }
}

/// Reads local SQLite table and view names in read-only mode.
String workspaceDatabasePreview(String root, String relative) {
  final candidate = _safeFile(root, relative);
  if (candidate == null) return 'Database is unavailable for preview.';
  try {
    return inspectSqlite(candidate);
  } on FormatException catch (error) {
    return error.message;
  }
}

/// Returns a repository status snapshot without refreshing remote refs.
Future<WorkspaceGit> workspaceGit(String root) async {
  final result = await _git(root, [
    'status',
    '--porcelain=v1',
    '--branch',
    '-z',
    '--untracked-files=all',
  ]);
  if (result == null) {
    return (
      branch: 'No Git status',
      changes: <WorkspaceChange>[],
      available: false
    );
  }

  final records = result.split('\x00');
  final changes = <WorkspaceChange>[];
  var branch = 'No branch';
  for (var index = 0; index < records.length; index++) {
    final record = records[index];
    if (record.startsWith('## ')) {
      branch = record.substring(3);
      continue;
    }
    if (record.length < 4) continue;
    final status = record.substring(0, 2);
    final name = record.substring(3);
    if (!_restrictedPath(name)) {
      changes.add((path: name, status: status));
    }
    if (status.contains('R') || status.contains('C')) index++;
  }

  return (branch: branch, changes: changes, available: true);
}

/// Returns linked checkout paths for the current Git repository.
Future<List<String>> workspaceWorktrees(String root) async {
  final result = await _git(root, ['worktree', 'list', '--porcelain', '-z']);
  return [
    for (final record in (result ?? '').split('\x00'))
      if (record.startsWith('worktree ')) record.substring(9),
  ];
}

/// Previews staged and unstaged changes for an individual path.
Future<String> workspaceDiff(String root, WorkspaceChange change) async {
  if (change.status == '??') {
    return 'Untracked file\n\n${workspaceFilePreview(root, change.path)}';
  }
  final diff = await _git(root, [
    '--literal-pathspecs',
    'diff',
    '--no-color',
    '--no-ext-diff',
    '--no-textconv',
    '--no-renames',
    'HEAD',
    '--',
    change.path,
  ]);
  return diff == null || diff.isEmpty
      ? 'No combined diff for this path. Git status: ${change.status}.'
      : diff;
}

Future<String?> _git(String root, List<String> arguments) async {
  try {
    final process = await Process.start(
      'git',
      [
        '--no-optional-locks',
        '-c',
        'core.fsmonitor=false',
        '-C',
        root,
        ...arguments,
      ],
      includeParentEnvironment: false,
      environment: {
        if (Platform.environment['PATH'] case final String value) 'PATH': value,
        'LC_ALL': 'C',
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_CONFIG_GLOBAL': Platform.isWindows ? 'NUL' : '/dev/null',
        'GIT_TERMINAL_PROMPT': '0',
      },
    );
    var truncated = false;
    final timer = Timer(const Duration(seconds: 4), process.kill);
    final errors = process.stderr.drain<void>();
    final bytes = <int>[];
    try {
      await for (final chunk in process.stdout) {
        final remaining = 512 * 1024 - bytes.length;
        bytes.addAll(chunk.take(remaining));
        if (chunk.length > remaining) {
          truncated = true;
          process.kill();
          break;
        }
      }
      await errors;
      final status = await process.exitCode;
      if (status != 0 && !truncated) return null;
      final value = const Utf8Decoder(allowMalformed: true).convert(bytes);
      if (!truncated) return value;
      final lastRecord = value.lastIndexOf('\x00');
      return lastRecord >= 0
          ? value.substring(0, lastRecord + 1)
          : '$value\nPreview truncated';
    } finally {
      timer.cancel();
    }
  } on ProcessException {
    return null;
  }
}
