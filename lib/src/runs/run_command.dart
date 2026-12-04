import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/harpy_spec.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:harpy/src/runs/frozen_run_plan.dart';
import 'package:harpy/src/runs/run_store.dart';
import 'package:sqlite3/sqlite3.dart';

/// Usage for the shared state and preparation commands.
const runCommandUsage =
    'harpy runs <list|show ID|events ID [--after SEQUENCE]|prepare MANIFEST [--ref REF]>';

/// Reports project-scoped run metadata or persists a preparation outcome.
Future<int> runRunCommand(
  List<String> arguments, {
  required String root,
}) async {
  final command = arguments.firstOrNull;
  final valid = switch (command) {
    'list' => arguments.length == 1,
    'show' => arguments.length == 2,
    'events' =>
      arguments.length == 2 ||
          arguments.length == 4 &&
              arguments[2] == '--after' &&
              _cursor(arguments[3]) != null,
    'prepare' =>
      arguments.length == 2 || arguments.length == 4 && arguments[2] == '--ref',
    _ => false,
  };
  if (!valid) {
    stderr.writeln('Usage: $runCommandUsage');
    return 64;
  }

  try {
    final canonical = await workspaceRoot(root);
    final frozen = command == 'prepare'
        ? FrozenRunPlan.fromResolved(
            await resolveHarpySpec(
              root: canonical,
              manifestPath: arguments[1],
              revision: arguments.length == 4 ? arguments[3] : 'HEAD',
            ),
          )
        : null;
    final store = RunStore();
    try {
      switch (command) {
        case 'list':
          _print({'runs': store.list(canonical)});
          return 0;
        case 'show':
          final snapshot = store.inspect(canonical, arguments[1]);
          if (snapshot == null) return _error('run_unavailable');
          _print({'run': snapshot});
          return 0;
        case 'events':
          if (store.status(canonical, arguments[1]) == null) {
            return _error('run_unavailable');
          }
          final cursor = arguments.length == 4 ? _cursor(arguments[3])! : 0;
          _print({
            'events': store.events(canonical, arguments[1], after: cursor),
          });
          return 0;
        case 'prepare':
          final run = store.recordUnavailable(canonical, frozen!);
          _print({'run': store.inspect(canonical, run)});
          return 1;
        default:
          throw StateError('Unknown runs command');
      }
    } finally {
      store.close();
    }
  } on HarpySpecException catch (error) {
    _print({
      'error': {'code': error.code, 'subject': error.subject},
    });
    return 1;
  } on FileSystemException {
    return _error('run_state_unavailable');
  } on SqliteException {
    return _error('run_state_unavailable');
  } on UnsupportedRunFormat catch (error) {
    _print({
      'error': {'code': 'unsupported_format_version', 'subject': error.format},
    });
    return 1;
  } on FormatException {
    return _error('invalid_resolved_run_plan');
  }
}

int? _cursor(String value) {
  final cursor = int.tryParse(value);
  return cursor == null || cursor < 0 ? null : cursor;
}

void _print(Map<String, Object?> report) =>
    stdout.writeln(jsonEncode({'version': 1, ...report}));

int _error(String code) {
  _print({
    'error': {'code': code},
  });
  return 1;
}
