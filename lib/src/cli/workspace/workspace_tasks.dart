import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:path/path.dart' as path;

/// Positions on the local task board.
enum TaskStage {
  /// Work that has not started.
  backlog('Backlog'),

  /// Work currently underway.
  active('In progress'),

  /// Work awaiting review.
  review('Review'),

  /// Completed work.
  done('Done');

  const TaskStage(this.label);

  /// Label displayed in the workspace.
  final String label;
}

/// Persistent task identified within one project.
typedef WorkspaceTask = ({int id, String title, TaskStage stage});

/// Stores the task board outside the project so tasks do not affect Git status.
class WorkspaceBoard {
  /// Selects the state file for the canonical project root.
  WorkspaceBoard(String root) : _file = workspaceStateFile('boards', root);

  final File _file;

  /// Loads tasks for the project.
  List<WorkspaceTask> read() {
    if (!_file.existsSync()) return [];

    final data = jsonDecode(_file.readAsStringSync()) as List<dynamic>;
    return [
      for (final task in data.cast<Map<String, dynamic>>())
        (
          id: task['id'] as int,
          title: task['title'] as String,
          stage: TaskStage.values.byName(task['stage'] as String),
        ),
    ];
  }

  /// Adds a backlog card and returns the saved board.
  List<WorkspaceTask> add(String title) => _update((tasks) {
        final id = tasks.isEmpty ? 1 : tasks.last.id + 1;
        tasks.add((id: id, title: title, stage: TaskStage.backlog));
      });

  /// Moves a card one column and returns the saved board.
  List<WorkspaceTask> move(int id, int direction) => _update((tasks) {
        final index = tasks.indexWhere((task) => task.id == id);
        if (index < 0) return;
        final task = tasks[index];
        final destination = (task.stage.index + direction)
            .clamp(0, TaskStage.values.length - 1);
        tasks[index] = (
          id: task.id,
          title: task.title,
          stage: TaskStage.values[destination],
        );
      });

  List<WorkspaceTask> _update(void Function(List<WorkspaceTask>) change) {
    _file.parent.createSync(recursive: true);
    final lock = File('${_file.path}.lock').openSync(mode: FileMode.append);
    try {
      lock.lockSync();
      final tasks = read();
      change(tasks);
      File('${_file.path}.tmp')
        ..writeAsStringSync(
          jsonEncode([
            for (final task in tasks)
              {'id': task.id, 'title': task.title, 'stage': task.stage.name},
          ]),
          flush: true,
        )
        ..renameSync(_file.path);
      return tasks;
    } finally {
      lock.closeSync();
    }
  }
}

/// A discoverable local coding-agent executable.
typedef WorkspaceAgent = ({String name, String executable, bool installed});

/// Checks the executable path without starting any agent.
List<WorkspaceAgent> workspaceAgents() {
  final directories = (Platform.environment['PATH'] ?? '')
      .split(Platform.isWindows ? ';' : ':');
  return [
    for (final (name, executable) in [
      ('Codex', 'codex'),
      ('Claude Code', 'claude'),
      ('MiMo Code', 'mimo'),
      ('OpenCode', 'opencode'),
    ])
      (
        name: name,
        executable: executable,
        installed: directories.where((directory) => directory.isNotEmpty).any(
          (directory) {
            final filename =
                Platform.isWindows ? '$executable.exe' : executable;
            final stat = FileStat.statSync(path.join(directory, filename));
            return stat.type == FileSystemEntityType.file &&
                (Platform.isWindows || stat.mode & 0x49 != 0);
          },
        ),
      ),
  ];
}
