import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/cli/harpy_context.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart';

/// A skill or MCP server that Harpy can supply to a project agent.
class WorkspaceIntegration {
  const WorkspaceIntegration._({
    required this.id,
    required this.name,
    required this.source,
    required this.description,
    required this.enabled,
    required this.preference,
    this.content,
    this.server,
  });

  /// Stable key used for project-local preferences.
  final String id;

  /// Display name.
  final String name;

  /// Project-relative source path or bundled source label.
  final String source;

  /// Short display-only explanation of what the integration provides.
  final String description;

  /// Whether this exact integration is enabled for the next turn.
  final bool enabled;

  /// The setting value that enables this integration.
  final Object preference;

  /// Skill instructions, when this is a skill.
  final String? content;

  /// Normalized Codex MCP configuration for a project server.
  final Map<String, Object>? server;

  /// Whether this row configures an MCP connection.
  bool get isMcp => id.startsWith('mcp:');

  /// Whether Harpy supplies this integration.
  bool get bundled => source == 'Harpy';

  /// Preference key stored separately for each integration.
  String get settingKey => 'integration:$id';
}

const _locations = [
  '.agents/skills',
  '.claude/skills',
  '.codex/skills',
  '.harpy/skills',
  'skills',
];
final _serverName = RegExp(r'^[A-Za-z0-9_-]{1,48}$');
final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

/// Finds project skills in conventional folders and ignores linked files.
Iterable<String> workspaceSkillPaths(String root) sync* {
  for (final location in _locations) {
    // Reject symlink ancestors before enumerating any directory.
    var directory = root;
    for (final segment in path.split(location)) {
      directory = path.join(directory, segment);
      if (FileSystemEntity.typeSync(directory, followLinks: false) !=
          FileSystemEntityType.directory) {
        break;
      }
    }
    if (directory != path.join(root, location) ||
        FileSystemEntity.typeSync(directory, followLinks: false) !=
            FileSystemEntityType.directory) {
      continue;
    }
    late final List<FileSystemEntity> entries;
    try {
      entries = Directory(directory).listSync(followLinks: false)
        ..sort((first, second) => first.path.compareTo(second.path));
    } on FileSystemException {
      continue;
    }
    for (final entry in entries.take(100)) {
      final filename = switch (entry) {
        Directory() => path.join(entry.path, 'SKILL.md'),
        File() when location == '.harpy/skills' && entry.path.endsWith('.md') =>
          entry.path,
        _ => null,
      };
      if (filename != null &&
          FileSystemEntity.typeSync(filename, followLinks: false) ==
              FileSystemEntityType.file) {
        yield path.relative(filename, from: root);
      }
    }
  }
}

String? _read(String root, String relative, int maxBytes) {
  final candidate = path.join(root, relative);
  if (FileSystemEntity.typeSync(candidate, followLinks: false) !=
      FileSystemEntityType.file) {
    return null;
  }
  final safe = workspaceFilePath(root, relative);
  if (safe == null) return null;
  final file = File(safe).openSync();
  try {
    final bytes = file.readSync(maxBytes + 1);
    if (bytes.length > maxBytes || bytes.contains(0)) return null;
    return utf8.decode(bytes);
  } finally {
    file.closeSync();
  }
}

String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

String? _shortDescription(Object? value) {
  if (value is! String) return null;
  final text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) return null;
  final runes = text.runes.take(141).toList();
  if (runes.length <= 140) return text;
  final prefix = String.fromCharCodes(runes.take(140));
  final end = prefix.lastIndexOf(' ');
  return '${end > 90 ? prefix.substring(0, end) : prefix}…';
}

String _skillDescription(String content) {
  final lines = const LineSplitter().convert(content);
  var start = 0;
  if (lines.firstOrNull?.trim() == '---') {
    final end = lines.indexWhere((line) => line.trim() == '---', 1);
    if (end != -1) {
      start = end + 1;
      try {
        final metadata = loadYaml(lines.getRange(1, end).join('\n'));
        if (metadata is Map) {
          final description = _shortDescription(metadata['description']);
          if (description != null) return description;
        }
      } on YamlException {
        // A malformed header does not prevent showing the surrounding skill.
      }
    }
  }
  var inComment = false;
  for (final raw in lines.skip(start)) {
    final line = raw.trim();
    if (line.startsWith('<!--')) inComment = true;
    if (inComment) {
      if (line.contains('-->')) inComment = false;
      continue;
    }
    if (line.startsWith('#') || line.isEmpty) continue;
    if (line.startsWith('```') || line.startsWith('~~~')) break;
    return _shortDescription(line) ?? 'Instructions for this project.';
  }
  return 'Instructions for this project.';
}

Map<String, Object>? _server(Object? raw, String root) {
  if (raw is! Map<String, dynamic>) return null;
  if (raw.keys.any(
    (key) => !['type', 'url', 'command', 'args', 'description'].contains(key),
  )) {
    return null;
  }
  final type = raw['type'];
  if (raw case {'url': final String url}
      when !raw.containsKey('command') &&
          !raw.containsKey('args') &&
          (type == null || type == 'http' || type == 'streamable-http')) {
    final uri = Uri.tryParse(url);
    if (_control.hasMatch(url) ||
        uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                ['localhost', '127.0.0.1', '::1'].contains(uri.host)))) {
      return null;
    }
    return {'url': uri.toString()};
  }
  if (raw case {
    'command': final String command,
  } when !raw.containsKey('url') && (type == null || type == 'stdio')) {
    final args = raw['args'] ?? const <String>[];
    if (command.trim().isEmpty ||
        _control.hasMatch(command) ||
        args is! List ||
        args.any((arg) => arg is! String || _control.hasMatch(arg))) {
      return null;
    }
    return {'command': command, 'args': args.cast<String>(), 'cwd': root};
  }
  return null;
}

/// Loads project integrations and checks local opt-ins against current content.
List<WorkspaceIntegration> readWorkspaceIntegrations(
  String root,
  Map<String, Object?> settings, {
  void Function(String message)? onProblem,
}) {
  WorkspaceIntegration item({
    required String id,
    required String name,
    required String source,
    required String description,
    required Object preference,
    String? content,
    Map<String, Object>? server,
  }) => WorkspaceIntegration._(
    id: id,
    name: name,
    source: source,
    description: description,
    preference: preference,
    enabled: (settings['integration:$id'] ?? (source == 'Harpy')) == preference,
    content: content,
    server: server,
  );

  final result = [
    for (final name in harpySkillNames)
      item(
        id: 'harpy:$name',
        name: name,
        source: 'Harpy',
        description: harpySkillDescription(name)!,
        preference: true,
        content: harpySkill(name),
      ),
  ];
  for (final relative in workspaceSkillPaths(root)) {
    String? content;
    try {
      content = _read(root, relative, 32 * 1024);
    } on FileSystemException {
      // An unavailable skill must not prevent unrelated integrations loading.
    } on FormatException {
      // Skill instructions must be text.
    }
    if (content == null || content.trim().isEmpty) {
      onProblem?.call('Unreadable or oversized project skill skipped.');
      continue;
    }
    result.add(
      item(
        id: 'skill:$relative',
        name: path.basename(relative) == 'SKILL.md'
            ? path.basename(path.dirname(relative))
            : path.basenameWithoutExtension(relative),
        source: relative,
        description: _skillDescription(content),
        preference: _digest(content),
        content: content,
      ),
    );
  }
  result.add(
    item(
      id: 'mcp:harpy',
      name: 'harpy',
      source: 'Harpy',
      description:
          'Read-only access to project metadata and enabled Harpy workflows.',
      preference: true,
    ),
  );
  Object? config;
  try {
    final manifest = _read(root, '.mcp.json', 32 * 1024);
    if (manifest == null) return result;
    config = jsonDecode(manifest);
  } on FileSystemException {
    onProblem?.call('Could not read .mcp.json. Project MCP is inactive.');
    return result;
  } on FormatException {
    onProblem?.call('Invalid .mcp.json. Project MCP is inactive.');
    return result;
  }
  if (config is! Map || config['mcpServers'] is! Map<String, dynamic>) {
    onProblem?.call('Expected mcpServers in .mcp.json.');
    return result;
  }
  final servers = config['mcpServers'] as Map<String, dynamic>;
  for (final name in servers.keys.toList()..sort()) {
    if (name == 'harpy' || !_serverName.hasMatch(name)) continue;
    final definition = servers[name];
    final server = _server(definition, root);
    if (server == null || definition is! Map) {
      onProblem?.call('Unsupported server configuration in .mcp.json.');
      continue;
    }
    result.add(
      item(
        id: 'mcp:$name',
        name: name,
        source: '.mcp.json',
        description:
            _shortDescription(definition['description']) ??
            (server.containsKey('url')
                ? 'Tools provided by an HTTP MCP server.'
                : 'Tools provided by a local MCP process.'),
        preference: _digest(jsonEncode(server)),
        server: server,
      ),
    );
  }
  return result;
}
