import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  final repository = Directory.current.absolute.path;
  late File cli;
  late Directory project;
  late File declaration;

  setUpAll(() async {
    final build = await Directory.systemTemp.createTemp('harpy-resource-cli-');
    addTearDown(() => build.delete(recursive: true));
    cli = File(path.join(build.path, 'harpy.dill'));
    final compiled = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      '--output=${cli.path}',
      path.join(repository, 'bin', 'harpy.dart'),
    ], workingDirectory: repository);
    expect(compiled.exitCode, 0, reason: '${compiled.stdout}\n${compiled.stderr}');
  });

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
    String operation, [
    List<String> options = const [],
  ]) => Process.run(Platform.resolvedExecutable, [
    cli.path,
    'resource',
    operation,
    path.basename(declaration.path),
    ...options,
  ], workingDirectory: project.path);

  Map<String, Object?> payload(ProcessResult result) =>
      jsonDecode(result.stdout as String) as Map<String, Object?>;

  List<Map<String, Object?>> report(ProcessResult result) =>
      (payload(result)['files']! as List<Object?>).cast<Map<String, Object?>>();

  File generated(String name) =>
      File(path.join(project.path, 'lib', 'resources', 'tickets', name));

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

  test(
    'adopts an exact historical recipe without rewriting generated source',
    () async {
      expect((await run('apply')).exitCode, 0);
      final source = generated('view.dart');
      final before = source.readAsStringSync();
      final receipt = generated('.harpy-resource.json')..deleteSync();
      final adoption = ['--recipe', '1'];
      final preview = await run('adopt', adoption);
      expect(preview.exitCode, 0, reason: preview.stderr.toString());
      expect(payload(preview)['applied'], isFalse);
      expect(receipt.existsSync(), isFalse);
      source.writeAsStringSync('// local change\n$before');
      final rejected = await run('adopt', [...adoption, '--apply']);
      expect(rejected.exitCode, 1);
      expect(report(rejected), contains(containsPair('action', 'conflict')));
      expect(receipt.existsSync(), isFalse);
      source.writeAsStringSync(before);
      final applied = await run('adopt', [...adoption, '--apply']);
      expect(applied.exitCode, 0, reason: applied.stderr.toString());
      expect(payload(applied)['applied'], isTrue);
      expect(receipt.readAsStringSync(), contains('"recipeVersion": 1'));
      expect(source.readAsStringSync(), before);
    },
  );

  test(
    'merges independent edits and refuses to apply a stale preview',
    () async {
      expect((await run('apply')).exitCode, 0);
      final view = generated('view.dart');
      final receipt = generated('.harpy-resource.json');
      final original = view.readAsStringSync();
      const local = '// local formatting preferences\n';
      view.writeAsStringSync('$local$original');
      const upgrade = ['--recipe', '2'];
      final preview = await run('upgrade', upgrade);
      expect(preview.exitCode, 0, reason: preview.stderr.toString());
      expect(payload(preview), containsPair('fromRecipe', 1));
      expect(payload(preview), containsPair('toRecipe', 2));
      expect(report(preview), contains(containsPair('action', 'merge')));
      expect(view.readAsStringSync(), '$local$original');
      final saved = File(path.join(project.path, 'reviewed-upgrade.json'))
        ..writeAsStringSync(preview.stdout as String);

      generated(
        'routes.dart',
      ).writeAsStringSync('// contact local owner\n', mode: FileMode.append);
      final stale = await run('upgrade', [
        ...upgrade,
        '--expect',
        path.basename(saved.path),
      ]);
      expect(stale.exitCode, 1);
      expect(payload(stale), containsPair('error', 'resource_preview_changed'));
      expect(
        payload(stale),
        containsPair('changedPaths', ['lib/resources/tickets/routes.dart']),
      );
      expect(view.readAsStringSync(), '$local$original');
      expect(receipt.readAsStringSync(), contains('"recipeVersion": 1'));

      final refreshed = await run('upgrade', upgrade);
      final revisedDigest = payload(refreshed)['previewSha256']! as String;
      final applied = await run('upgrade', [
        ...upgrade,
        '--expect',
        revisedDigest,
      ]);
      expect(applied.exitCode, 0, reason: applied.stderr.toString());
      expect(payload(applied), containsPair('migrations', isEmpty));
      expect(view.readAsStringSync(), startsWith(local));
      expect(view.readAsStringSync(), contains('<caption>tickets</caption>'));
      expect(
        generated('routes.dart').readAsStringSync(),
        endsWith('// contact local owner\n'),
      );
      expect(receipt.readAsStringSync(), contains('"recipeVersion": 2'));
    },
  );

  test('retains overlapping edits and rejects tampered provenance', () async {
    expect((await run('apply')).exitCode, 0);
    final view = generated('view.dart');
    final customized = view.readAsStringSync().replaceFirst(
      '<table><thead><tr>',
      '<table><caption>Local title</caption><thead><tr>',
    );
    view.writeAsStringSync(customized);
    final conflict = await run('upgrade', ['--recipe', '2']);
    expect(conflict.exitCode, 1);
    expect(report(conflict), contains(containsPair('action', 'conflict')));
    expect(view.readAsStringSync(), customized);
    final receipt = generated('.harpy-resource.json');
    final reviewedReceipt = receipt.readAsStringSync();
    receipt.writeAsStringSync('{"recipeVersion":1}');
    final invalid = await run('upgrade', ['--recipe', '2']);
    expect(invalid.exitCode, 1);
    expect(invalid.stderr, contains('does not match a supported recipe'));
    expect(view.readAsStringSync(), customized);
    receipt.writeAsStringSync(reviewedReceipt);

    final file = report(
      conflict,
    ).singleWhere((row) => row['action'] == 'conflict');
    final resolution = File(path.join(project.path, 'review.json'));
    final content = customized.replaceFirst('Local title', 'Reviewed title');
    final review = {
      file['path']! as String: {
        'expectedSha256': file['expectedSha256'],
        'content': content,
      },
    };
    resolution.writeAsStringSync(jsonEncode(review));
    final args = [
      '--recipe',
      '2',
      '--resolution',
      path.basename(resolution.path),
    ];
    final preview = await run('upgrade', args);
    expect(preview.exitCode, 0, reason: preview.stderr.toString());
    expect(report(preview), contains(containsPair('action', 'resolve')));
    expect(view.readAsStringSync(), customized);
    final expected = payload(preview)['previewSha256']! as String;
    final applied = await run('upgrade', [...args, '--expect', expected]);
    expect(applied.exitCode, 0, reason: applied.stderr.toString());
    expect(view.readAsStringSync(), content);
  });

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
