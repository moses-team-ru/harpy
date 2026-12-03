import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/harpy_spec.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

const change = 'scaffold-agent-ready-resource';
const requirement = 'Generate a verifiable read-only resource';
const scenario = 'Inspect the generated ticket list';
const secondScenario = 'Verify the feature in a disposable database';
const specPath = 'openspec/changes/$change/specs/project-cli/spec.md';
const manifestPath = 'ticket.harpy.json';

void main() {
  late Directory root;
  late String original;
  late Map<String, Object?> manifest;
  late Map<String, Object?> registry;
  late List<Map<String, Object?>> acceptance;
  final repository = Directory.current.absolute.path;
  final ticketSpec = File(path.join(repository, specPath)).readAsStringSync();

  Map<String, String> reference(String title) => {
        'capability': 'project-cli',
        'requirement': requirement,
        'scenario': title,
      };

  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: root.path);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    return (result.stdout as String).trim();
  }

  void write(String file, String contents) {
    File(path.join(root.path, file))
      ..createSync(recursive: true)
      ..writeAsStringSync(contents);
  }

  String commit() {
    git(['add', '.']);
    git([
      '-c',
      'user.name=Fixture',
      '-c',
      'user.email=fixture@example.invalid',
      '-c',
      'commit.gpgsign=false',
      '-c',
      'core.hooksPath=/dev/null',
      'commit',
      '-qm',
      'Fixture'
    ]);
    return git(['rev-parse', 'HEAD']);
  }

  void writeDocuments() {
    write(manifestPath, jsonEncode(manifest));
    write('harpy.checks.json', jsonEncode(registry));
  }

  Future<Map<String, Object?>> plan({String revision = 'HEAD'}) =>
      resolveHarpySpec(
          root: root.path, manifestPath: manifestPath, revision: revision);

  Matcher rejects(String code, String subject) => throwsA(
        isA<HarpySpecException>()
            .having((error) => error.code, 'code', code)
            .having((error) => error.subject, 'subject', subject),
      );

  setUp(() {
    root = Directory.systemTemp.createTempSync('harpy-spec-');
    git(['init', '-q']);
    acceptance = [
      {
        'id': 'ticket-list',
        ...reference(scenario),
        'checks': ['ticket-http']
      },
      {
        'id': 'ticket-db',
        ...reference(secondScenario),
        'checks': ['ticket-fixture'],
      },
    ];
    manifest = {
      'version': 1,
      'change': change,
      'policy': 'local-fixture',
      'acceptance': acceptance,
    };
    registry = {
      'version': 1,
      'policies': {
        'local-fixture': {'workspaceWrite': true, 'network': false},
      },
      'checks': {
        'ticket-http': {
          'argv': ['dart', 'missing-check.dart'],
          'covers': [
            {'change': change, ...reference(scenario)},
          ],
        },
        'ticket-fixture': {
          'argv': ['dart', 'missing-fixture.dart'],
          'covers': [
            {'change': change, ...reference(secondScenario)},
          ],
        },
      },
      'required': {
        change: [reference(scenario), reference(secondScenario)],
      },
    };
    writeDocuments();
    write(specPath, ticketSpec);
    original = commit();
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('the CLI previews one committed revision from a nested directory',
      () async {
    write('harpy.checks.json', 'unreviewed registry');
    write(specPath, 'unreviewed spec');
    write(manifestPath, 'unreviewed manifest');
    write('nested/file.txt', 'untracked work');
    final before = git(['status', '--porcelain']);
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=$repository/.dart_tool/package_config.json',
        '$repository/bin/harpy.dart',
        'spec',
        'plan',
        manifestPath,
        '--json',
        '--ref',
        original,
      ],
      workingDirectory: path.join(root.path, 'nested'),
    );
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final report = jsonDecode(result.stdout as String) as Map<String, Object?>;
    expect(report['revision'], original);
    expect(report['permissions'], {'workspaceWrite': true, 'network': false});
    expect(report['checks'], {
      'ticket-http': ['dart', 'missing-check.dart'],
      'ticket-fixture': ['dart', 'missing-fixture.dart'],
    });
    final documents = report['documents']! as Map<String, Object?>;
    expect(documents.keys,
        unorderedEquals([manifestPath, 'harpy.checks.json', specPath]));
    for (final digest in documents.values) {
      expect(digest, matches(RegExp(r'^[a-f0-9]{64}$')));
    }
    expect(git(['status', '--porcelain']), before);
  });

  test('the plan binds scenarios to checks approved for them', () async {
    acceptance.first['checks'] = ['ticket-fixture'];
    writeDocuments();
    commit();
    await expectLater(
        plan(), rejects('check_scope_mismatch', 'ticket-list:ticket-fixture'));
  });

  test('enforces required coverage in the committed registry', () async {
    acceptance.removeLast();
    writeDocuments();
    commit();
    await expectLater(
        plan(), rejects('missing_required_scenario', secondScenario));
  });

  test('rejects an empty or unknown check list', () async {
    acceptance.first['checks'] = <String>[];
    writeDocuments();
    commit();
    await expectLater(plan(), rejects('missing_check', 'ticket-list'));
    acceptance.first['checks'] = ['unknown'];
    writeDocuments();
    commit();
    await expectLater(plan(), rejects('unknown_check', 'ticket-list:unknown'));
  });

  test('rejects duplicate IDs, unresolved scenarios and injected commands',
      () async {
    final ticket = acceptance.first;
    acceptance.last['id'] = ticket['id'];
    writeDocuments();
    commit();
    await expectLater(plan(), rejects('duplicate_scenario', 'ticket-list'));

    acceptance.last['id'] = 'ticket-db';
    ticket['scenario'] = 'Removed ticket scenario';
    writeDocuments();
    commit();
    await expectLater(plan(), rejects('unknown_scenario', 'ticket-list'));

    manifest['command'] = 'unreviewed command';
    writeDocuments();
    commit();
    await expectLater(
        plan(), rejects('unknown_field', '$manifestPath:command'));
  });

  test('ignores OpenSpec headings inside fenced examples and removal sections',
      () async {
    write(specPath, '''
## ADDED Requirements

~~~
### Requirement: $requirement
#### Scenario: $scenario
~~~

## REMOVED Requirements

### Requirement: $requirement
#### Scenario: $scenario
''');
    commit();
    await expectLater(plan(), rejects('unknown_scenario', 'ticket-list'));
  });

  test('rejects unsupported versions and paths outside the revision', () async {
    manifest['version'] = 2;
    writeDocuments();
    commit();
    await expectLater(plan(), rejects('unsupported_version', manifestPath));
    await expectLater(
      resolveHarpySpec(root: root.path, manifestPath: '../ticket.harpy.json'),
      rejects('invalid_document_path', '../ticket.harpy.json'),
    );
    await expectLater(
        plan(revision: 'missing'), rejects('revision_unavailable', 'missing'));
    expect((await plan(revision: original))['revision'], original);
  });
}
