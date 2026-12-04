import 'dart:io';

import 'package:harpy/src/cli/workspace/workspace_integrations.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  late Directory temporary;
  late String root;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('harpy-integrations-test-');
    root = temporary.resolveSymbolicLinksSync();
  });
  tearDown(() => temporary.deleteSync(recursive: true));

  void write(String filename, String text) {
    final file = File(path.join(root, filename));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(text);
  }

  WorkspaceIntegration read(
    String id, [
    Map<String, Object?> settings = const {},
  ]) => readWorkspaceIntegrations(
    root,
    settings,
  ).singleWhere((item) => item.id == id);

  test(
    'Harpy defaults on and project opt-ins bind to the selected content',
    () {
      const file = '.agents/skills/triage/SKILL.md';
      const skillId = 'skill:$file';
      write(file, '# Triage');
      write(
        '.mcp.json',
        '{"mcpServers":{"docs":{"url":"https://example.invalid/mcp"}}}',
      );
      expect(read('harpy:security').enabled, isTrue);
      expect(
        read('harpy:security', {'integration:harpy:security': false}).enabled,
        isFalse,
      );
      expect(read('mcp:harpy').enabled, isTrue);
      expect(read(skillId).enabled, isFalse);
      final skill = read(skillId);
      final server = read('mcp:docs');
      expect(server.enabled, isFalse);
      final saved = {
        skill.settingKey: skill.preference,
        server.settingKey: server.preference,
      };
      expect(read(skillId, saved).enabled, isTrue);
      expect(read('mcp:docs', saved).enabled, isTrue);
      write(file, '# Different instructions');
      write(
        '.mcp.json',
        '{"mcpServers":{"docs":{"command":"another-server"}}}',
      );
      expect(read(skillId, saved).enabled, isFalse);
      expect(read('mcp:docs', saved).enabled, isFalse);
    },
  );

  test('shows descriptions without changing server transport or opt-in', () {
    const skill = 'skills/triage/SKILL.md';
    write(skill, '''
---
description: >
  Triage incoming tickets.
  Route escalations to the support team.
---
# Triage
''');
    write('.mcp.json', '''
{"mcpServers":{"docs":{
  "url":"https://example.invalid/mcp",
  "description":"Search the team playbook."
}}}
''');
    expect(
      read('skill:$skill').description,
      'Triage incoming tickets. Route escalations to the support team.',
    );
    final docs = read('mcp:docs');
    expect(docs.description, 'Search the team playbook.');
    expect(docs.server, {'url': 'https://example.invalid/mcp'});
    final saved = {docs.settingKey: docs.preference};
    write(
      '.mcp.json',
      '{"mcpServers":{"docs":{"url":"https://example.invalid/mcp"}}}',
    );
    expect(read('mcp:docs', saved).enabled, isTrue);
    expect(
      read('mcp:docs').description,
      'Tools provided by an HTTP MCP server.',
    );
  });

  test('a malformed project skill does not hide the other integrations', () {
    write('skills/valid/SKILL.md', '# Valid skill');
    final bad = File(path.join(root, 'skills', 'bad', 'SKILL.md'));
    bad.parent.createSync(recursive: true);
    bad.writeAsBytesSync([0xff]);
    final issues = <String>[];
    final items = readWorkspaceIntegrations(root, {}, onProblem: issues.add);
    expect(items.any((item) => item.name == 'harpy' && item.enabled), isTrue);
    expect(items.any((item) => item.name == 'valid'), isTrue);
    expect(items.any((item) => item.name == 'bad'), isFalse);
    expect(issues, hasLength(1));
  });

  test(
    'bad MCP entries are inactive while valid entries and skills remain available',
    () {
      write('.mcp.json', '''
{"mcpServers":{
  "harpy":{"command":"replace"},
  "unsafe":{"url":"file:///tmp"},
  "invalid.name":{"url":"https://example.invalid"},
  "local":{"command":"fixture","args":["--serve"]}}}
''');
      final issues = <String>[];
      final integrations = readWorkspaceIntegrations(
        root,
        {},
        onProblem: issues.add,
      );
      expect(
        integrations.where((item) => item.isMcp).map((item) => item.name),
        ['harpy', 'local'],
      );
      expect(read('mcp:local').server, {
        'command': 'fixture',
        'args': ['--serve'],
        'cwd': root,
      });
      expect(issues, isNotEmpty);
      write('.mcp.json', '{broken');
      expect(
        readWorkspaceIntegrations(root, {}).where((item) => !item.bundled),
        isEmpty,
      );
    },
  );

  test('skips symlinked skill directories and manifests', () {
    write('outside/triage/SKILL.md', '# Hidden through a link');
    Link(path.join(root, '.agents')).createSync(path.join(root, 'outside'));
    Link(path.join(root, 'skills')).createSync(path.join(root, 'outside'));
    write(
      'outside/servers.json',
      '{"mcpServers":{"docs":{"url":"https://example.invalid"}}}',
    );
    Link(
      path.join(root, '.mcp.json'),
    ).createSync(path.join(root, 'outside/servers.json'));
    expect(
      readWorkspaceIntegrations(root, {}).every((item) => item.bundled),
      isTrue,
    );
  }, skip: Platform.isWindows);
}
