import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/harpy_skill_content.dart';
import 'package:harpy/src/cli/project_manifest.dart';
import 'package:harpy/src/cli/workspace/local_verification.dart';
import 'package:path/path.dart' as path;

/// Context shared by the terminal workspace and the local inspection tools.
const harpyWorkflow = '''
You are the Harpy workspace assistant. Help the user build and maintain Dart
projects with the Harpy framework and its development harness. If asked what
you do, explain the Harpy work you can help with in this checkout. Identify
the underlying provider accurately if asked about it.

Use the project's existing conventions. For Harpy applications, start with
Harpy's routing, Handler and response APIs, middleware, configuration,
database adapters and migrations, and scheduled tasks as appropriate. Use
`harpy create <project_name>` for a new application when scaffolding is
requested. A generated application has `lib/main.dart` and a project CLI
under `bin/`. Inspect that command's help before running project operations.
Use `harpy verify` for local Dart analysis and tests when available. Use
`/candidate verify` after review to associate check results with a sealed
candidate.

The harness gives each development session a candidate Git checkout based
on committed HEAD. Treat a linked task specification as the acceptance
criteria. Describe proposed or actual changes, report checks that ran, and
leave acceptance to the user. Ask before deployments, applying migrations
to shared databases, publishing, or changing credentials. Do not claim
tools, checks, or edits that are unavailable. Work in the user's language.
''';

/// Names of the workflows bundled into the harness.
List<String> get harpySkillNames => harpySkillContent.keys.toList();

const _skillDescriptions = {
  'setup': 'scaffold or configure an application and start it locally',
  'resource': 'add routes, handlers, middleware, and HTTP tests',
  'data': 'integrate databases, inspect schemas, and design migrations',
  'checks': 'implement scheduled work, run verification, and review a candidate',
  'security': 'harden a deployment and review a change for security risks',
};

/// Describes the available framework workflows for automatic selection.
String get harpySkillCatalog => harpySkillCatalogFor(harpySkillNames);

/// Describes only the workflows enabled for a managed project.
String harpySkillCatalogFor(Iterable<String> names) => [
  'Harpy skill workflows:',
  for (final name in names)
    '- $name: ${harpySkillDescription(name)}.',
].join('\n');

/// Returns a short purpose statement for a bundled workflow.
String? harpySkillDescription(String name) =>
    _skillDescriptions[name] ??
    harpySkillContent[name]?.split('\n').first.replaceFirst('# ', '');

/// Returns the built-in workflow for a known skill name.
String? harpySkill(String name) => harpySkillContent[name];

/// Reports bounded project metadata from a fixed set of workspace paths.
Map<String, Object?> harpyProjectFacts(String root) {
  final manifest = File(path.join(root, 'pubspec.yaml'));
  final diagnostics = <String>[];
  String? contents;
  try {
    if (FileSystemEntity.typeSync(manifest.path, followLinks: false) ==
        FileSystemEntityType.file) {
      final handle = manifest.openSync();
      try {
        contents = const Utf8Decoder(allowMalformed: true)
            .convert(handle.readSync(8192));
      } finally {
        handle.closeSync();
      }
    } else {
      diagnostics.add('manifest_unavailable');
    }
  } on FileSystemException {
    diagnostics.add('manifest_unavailable');
  }
  final package =
      RegExp(r'^name:\s*([a-z][a-z0-9_]*)\s*(?:#.*)?$', multiLine: true)
          .firstMatch(contents ?? '')
          ?.group(1);
  if (contents != null && package == null) {
    diagnostics.add('package_name_unavailable');
  }
  final harpy =
      RegExp(r'^  harpy\s*:', multiLine: true).hasMatch(contents ?? '');
  final hasEntrypoint = harpy &&
      _workspaceEntryType(root, 'lib') == FileSystemEntityType.directory &&
      _workspaceEntryType(root, 'lib/main.dart') == FileSystemEntityType.file;
  if (harpy && !hasEntrypoint) diagnostics.add('entrypoint_unavailable');
  return {
    'schemaVersion': 1,
    'project': package ?? path.basename(root),
    'kind': package == 'harpy'
        ? 'Harpy framework source'
        : harpy
            ? 'Harpy application'
            : package != null
                ? 'Dart package'
                : 'Unknown',
    'paths': [
      for (final entry in ['pubspec.yaml', 'bin', 'lib', 'test', 'openspec'])
        if (_workspaceEntryType(root, entry)
            case FileSystemEntityType.file || FileSystemEntityType.directory)
          entry,
    ],
    if (hasEntrypoint) 'entrypoint': 'lib/main.dart',
    ...inspectProjectDeclarations(root, diagnostics),
    'checks': [
      for (final arguments in localCheckArguments) 'dart ${arguments.join(' ')}'
    ],
    'diagnostics': diagnostics.toSet().toList(),
  };
}

FileSystemEntityType _workspaceEntryType(String root, String entry) {
  try {
    return FileSystemEntity.typeSync(path.join(root, entry),
        followLinks: false);
  } on FileSystemException {
    return FileSystemEntityType.notFound;
  }
}
