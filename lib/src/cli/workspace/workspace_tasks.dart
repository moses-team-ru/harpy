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
typedef WorkspaceTask = ({
  int id,
  String title,
  String description,
  TaskStage stage,
  String? spec,
  String? outcome,
});

/// An atomic board update. A supplied spec field with a null path clears it.
typedef WorkspaceTaskPatch = ({
  int? id,
  String? title,
  String? description,
  ({String? path})? spec,
  TaskStage? stage,
});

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
          description: task['description'] as String? ?? '',
          stage: TaskStage.values.byName(task['stage'] as String),
          spec: task['spec'] as String?,
          outcome: task['outcome'] as String?,
        ),
    ];
  }

  /// Adds a backlog card and returns the saved board.
  List<WorkspaceTask> add(
    String title, {
    String description = '',
    String? spec,
  }) => _update((tasks) {
    final id = tasks.isEmpty ? 1 : tasks.last.id + 1;
    tasks.add((
      id: id,
      title: title,
      description: description,
      stage: TaskStage.backlog,
      spec: spec,
      outcome: null,
    ));
  });

  /// Saves a batch and returns the affected cards with their assigned IDs.
  ///
  /// A repeated creation with the same title, description, and spec returns
  /// the existing card. Updates by ID preserve any fields omitted by the caller.
  ({List<WorkspaceTask> board, List<WorkspaceTask> saved}) saveBatch(
    List<WorkspaceTaskPatch> patches,
  ) {
    final saved = <WorkspaceTask>[];
    final board = _update((tasks) {
      for (final patch in patches) {
        if (patch.id == null) {
          final title = patch.title;
          if (title == null || title.isEmpty) {
            throw const FormatException('A new card requires a title.');
          }
          final description = patch.description ?? '';
          final spec = patch.spec?.path;
          final existing = tasks
              .where(
                (task) =>
                    task.title == title &&
                    task.description == description &&
                    task.spec == spec,
              )
              .firstOrNull;
          if (existing != null) {
            saved.add(existing);
            continue;
          }
          final card = (
            id: tasks.isEmpty ? 1 : tasks.last.id + 1,
            title: title,
            description: description,
            stage: patch.stage ?? TaskStage.backlog,
            spec: spec,
            outcome: null as String?,
          );
          tasks.add(card);
          saved.add(card);
        } else {
          final index = tasks.indexWhere((task) => task.id == patch.id);
          if (index < 0) throw FormatException('Unknown card #${patch.id}.');
          final task = tasks[index];
          final description = patch.description ?? task.description;
          final spec = patch.spec == null ? task.spec : patch.spec!.path;
          final card = (
            id: task.id,
            title: patch.title ?? task.title,
            description: description,
            stage: patch.stage ?? task.stage,
            spec: spec,
            outcome: spec == task.spec && description == task.description
                ? task.outcome
                : null,
          );
          tasks[index] = card;
          saved.add(card);
        }
      }
    });
    return (board: board, saved: saved);
  }

  /// Updates the changed fields while retaining the card's latest stage.
  List<WorkspaceTask> edit(
    WorkspaceTask original, {
    required String title,
    required String description,
    required String? spec,
  }) => _update((tasks) {
    final index = tasks.indexWhere((task) => task.id == original.id);
    if (index < 0) throw StateError('Task unavailable');
    final task = tasks[index];
    final nextDescription = description == original.description
        ? task.description
        : description;
    final nextSpec = spec == original.spec ? task.spec : spec;
    tasks[index] = (
      id: task.id,
      title: title == original.title ? task.title : title,
      description: nextDescription,
      stage: task.stage,
      spec: nextSpec,
      outcome: nextSpec == task.spec && nextDescription == task.description
          ? task.outcome
          : null,
    );
  });

  /// Moves a card one column and returns the saved board.
  List<WorkspaceTask> move(int id, int direction) => _update((tasks) {
    final index = tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    final task = tasks[index];
    final destination = (task.stage.index + direction).clamp(
      0,
      TaskStage.values.length - 1,
    );
    tasks[index] = (
      id: task.id,
      title: task.title,
      description: task.description,
      stage: TaskStage.values[destination],
      spec: task.spec,
      outcome: task.outcome,
    );
  });

  /// Links a Markdown specification to an existing card.
  List<WorkspaceTask> link(int id, String spec) =>
      _changeDetails(id, spec: spec);

  /// Records the outcome of a provider turn without changing the card stage.
  List<WorkspaceTask> recordOutcome(WorkspaceTask task, String outcome) =>
      _changeDetails(task.id, expected: task, outcome: outcome);

  List<WorkspaceTask> _changeDetails(
    int id, {
    String? spec,
    WorkspaceTask? expected,
    String? outcome,
  }) => _update((tasks) {
    final index = tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    final task = tasks[index];
    if (expected != null &&
        (expected.spec != task.spec ||
            expected.description != task.description)) {
      return;
    }
    tasks[index] = (
      id: task.id,
      title: task.title,
      description: task.description,
      stage: task.stage,
      spec: spec ?? task.spec,
      outcome: spec == null ? outcome : null,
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
              {
                'id': task.id,
                'title': task.title,
                if (task.description.isNotEmpty)
                  'description': task.description,
                'stage': task.stage.name,
                if (task.spec != null) 'spec': task.spec,
                if (task.outcome != null) 'outcome': task.outcome,
              },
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
  final directories = (Platform.environment['PATH'] ?? '').split(
    Platform.isWindows ? ';' : ':',
  );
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
        installed: directories.where((directory) => directory.isNotEmpty).any((
          directory,
        ) {
          final filename = Platform.isWindows ? '$executable.exe' : executable;
          final stat = FileStat.statSync(path.join(directory, filename));
          return stat.type == FileSystemEntityType.file &&
              (Platform.isWindows || stat.mode & 0x49 != 0);
        }),
      ),
  ];
}
