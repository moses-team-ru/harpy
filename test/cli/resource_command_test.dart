import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  final repository = Directory.current.absolute.path;
  late Directory project;
  late File declaration;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('harpy-resource-');
    File(
      path.join(project.path, 'pubspec.yaml'),
    ).writeAsStringSync('name: resource_fixture\n');
    declaration = File(path.join(project.path, 'ticket.json'))
      ..writeAsStringSync('{"name":"tickets","fields":["title","summary"]}');
  });

  tearDown(() => project.delete(recursive: true));

  Future<ProcessResult> run(
    String operation,
  ) => Process.run(Platform.resolvedExecutable, [
    '--packages=${path.join(repository, '.dart_tool', 'package_config.json')}',
    path.join(repository, 'bin', 'harpy.dart'),
    'resource',
    operation,
    path.basename(declaration.path),
  ], workingDirectory: project.path);

  List<Map<String, Object?>> report(ProcessResult result) {
    final decoded = jsonDecode(result.stdout as String) as Map<String, Object?>;
    return (decoded['files']! as List<Object?>).cast<Map<String, Object?>>();
  }

  test('plans without writing and applies repeatably', () async {
    final preview = await run('plan');
    expect(preview.exitCode, 0, reason: preview.stderr.toString());
    final files = report(preview);
    expect(files.map((file) => file['action']), everyElement('create'));
    expect(
      files.map((file) => file['path']),
      containsAll([
        'lib/resources/tickets/migration.dart',
        'lib/resources/tickets/read.dart',
        'lib/resources/tickets/routes.dart',
        'lib/resources/tickets/view.dart',
        'test/resources/tickets_test.dart',
        'openspec/changes/add-tickets-resource/specs/tickets-resource/spec.md',
      ]),
    );
    for (final file in files) {
      expect(
        File(path.join(project.path, file['path']! as String)).existsSync(),
        isFalse,
      );
    }

    final applied = await run('apply');
    expect(applied.exitCode, 0, reason: applied.stderr.toString());
    expect(report(applied), files);
    final repeated = await run('apply');
    expect(repeated.exitCode, 0, reason: repeated.stderr.toString());
    expect(
      report(repeated).map((file) => file['action']),
      everyElement('unchanged'),
    );
    expect(
      report(repeated).map((file) => file['sha256']),
      files.map((file) => file['sha256']),
    );
  });

  test('reports customized files before writing anything', () async {
    final custom =
        File(path.join(project.path, 'lib/resources/tickets/routes.dart'))
          ..createSync(recursive: true)
          ..writeAsStringSync('// Existing routes\n');
    final rejected = await run('apply');
    expect(rejected.exitCode, 1);
    expect(report(rejected), contains(containsPair('action', 'conflict')));
    expect(custom.readAsStringSync(), '// Existing routes\n');
    expect(
      File(path.join(custom.parent.path, 'migration.dart')).existsSync(),
      isFalse,
    );
    expect(
      Directory(path.join(project.path, 'openspec')).existsSync(),
      isFalse,
    );
  });

  test(
    'treats a symlinked destination as a conflict',
    () async {
      final destination = Directory(path.join(project.path, 'elsewhere'))
        ..createSync();
      Link(path.join(project.path, 'lib')).createSync(destination.path);
      final rejected = await run('apply');
      expect(rejected.exitCode, 1);
      expect(report(rejected), contains(containsPair('action', 'conflict')));
      expect(destination.listSync(), isEmpty);
      expect(Directory(path.join(project.path, 'test')).existsSync(), isFalse);
    },
    skip: Platform.isWindows
        ? 'Creating symlinks can require elevation.'
        : null,
  );

  test('rejects unsafe names and reserved fields', () async {
    for (final invalid in [
      '{"name":"../tickets","fields":["title"]}',
      '{"name":"tickets","fields":["tenant_id"]}',
      '{"name":"tickets","fields":["title","title"]}',
      '{"name":"tickets","fields":["title"],"editable":true}',
    ]) {
      declaration.writeAsStringSync(invalid);
      final rejected = await run('apply');
      expect(rejected.exitCode, 1);
      expect(rejected.stdout, isEmpty);
      expect(Directory(path.join(project.path, 'lib')).existsSync(), isFalse);
    }
  });
}
