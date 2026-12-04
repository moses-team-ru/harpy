import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:harpy/src/security/unique_json.dart';
import 'package:path/path.dart' as path;

part 'harpy_spec_migration.dart';

const _registryPath = 'harpy.checks.json';
const _maxDocumentBytes = 256 * 1024;
final _identifier = RegExp(r'^[a-z][a-z0-9-]*$');
final _commit = RegExp(r'^(?:[a-f0-9]{40}|[a-f0-9]{64})$');

/// A validation failure that can be presented as a stable CLI diagnostic.
class HarpySpecException implements Exception {
  /// Creates a diagnostic for an invalid or unavailable plan input.
  const HarpySpecException(this.code, this.subject);

  /// Machine-readable reason for the failure.
  final String code;

  /// Invalid reference or document.
  final String subject;
}

/// Resolves a read-only plan using files committed at [revision].
Future<Map<String, Object?>> resolveHarpySpec({
  required String root,
  required String manifestPath,
  String revision = 'HEAD',
}) async => (await _resolveHarpySpec(root, manifestPath, revision)).plan;

typedef _ResolvedSpec = ({
  Map<String, Object?> plan,
  Map<String, Object?> manifest,
});

Future<_ResolvedSpec> _resolveHarpySpec(
  String root,
  String manifestPath,
  String revision, {
  String? replacement,
}) async {
  _checkPath(manifestPath);
  final base = await _git(root, [
    'rev-parse',
    '--verify',
    '--end-of-options',
    '$revision^{commit}',
  ]);
  final commit = base?.trim();
  if (commit == null || !_commit.hasMatch(commit)) {
    throw HarpySpecException('revision_unavailable', revision);
  }
  final documents = <String, String>{};

  Future<String> read(String filename) async {
    final listing = await _git(root, [
      'ls-tree',
      '-z',
      commit,
      '--',
      ':(literal)$filename',
    ]);
    final entry = RegExp(
      r'^(100644|100755) blob ([a-f0-9]+)\t([^\x00]+)\x00$',
    ).firstMatch(listing ?? '');
    if (entry == null || entry.group(3) != filename) {
      throw HarpySpecException('document_unavailable', filename);
    }
    final object = entry.group(2)!;
    final size = int.tryParse(
      (await _git(root, ['cat-file', '-s', object]))?.trim() ?? '',
    );
    if (size == null || size > _maxDocumentBytes) {
      throw HarpySpecException('document_size_invalid', filename);
    }
    final bytes = await _gitBytes(root, ['cat-file', 'blob', object]);
    if (bytes == null || bytes.length != size) {
      throw HarpySpecException('document_unavailable', filename);
    }
    documents[filename] = sha256.convert(bytes).toString();
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw HarpySpecException('document_invalid_utf8', filename);
    }
  }

  final source = await read(manifestPath);
  if (replacement != null) {
    final bytes = utf8.encode(replacement);
    if (bytes.length > _maxDocumentBytes) {
      throw HarpySpecException('document_size_invalid', manifestPath);
    }
    documents[manifestPath] = sha256.convert(bytes).toString();
  }
  final manifest = _jsonObject(replacement ?? source, manifestPath);
  final registry = _jsonObject(await read(_registryPath), _registryPath);
  final manifestVersion = _version(manifest, manifestPath, supported: {1, 2});
  _version(registry, _registryPath);
  _keys(manifest, {
    'version',
    'change',
    'policy',
    'acceptance',
    if (manifestVersion == 2) 'relatedChanges',
  }, manifestPath);
  _keys(registry, {'version', 'policies', 'checks', 'required'}, _registryPath);
  final change = _id(manifest['change'], 'change');
  final relatedChanges = manifestVersion == 2
      ? _ids(manifest['relatedChanges'], 'relatedChanges')
      : const <String>[];
  if (relatedChanges.contains(change)) {
    throw HarpySpecException('duplicate_identifier', 'relatedChanges:$change');
  }
  final changes = {change, ...relatedChanges};
  final policy = _id(manifest['policy'], 'policy');
  final policies = registry['policies'];
  if (policies is! Map<String, Object?>) {
    throw const HarpySpecException('invalid_registry', 'policies');
  }
  final settings = policies[policy];
  if (settings == null) {
    throw HarpySpecException('unknown_policy', policy);
  }
  if (settings is! Map<String, Object?> ||
      settings['workspaceWrite'] is! bool ||
      settings['network'] is! bool) {
    throw HarpySpecException('invalid_policy', policy);
  }
  _keys(settings, {'workspaceWrite', 'network'}, policy);
  final registered = registry['checks'];
  if (registered is! Map<String, Object?>) {
    throw const HarpySpecException('invalid_registry', 'checks');
  }
  final acceptance = manifest['acceptance'];
  if (acceptance is! List<Object?> || acceptance.isEmpty) {
    throw const HarpySpecException('acceptance_required', 'acceptance');
  }

  final specifications = <String, Set<(String, String)>>{};
  final scenarioIds = <String>{};
  final coveredChanges = <String>{};
  final selectedReferences = <(String, String, String)>{};
  final scenarios = <Map<String, Object?>>[];
  final usedChecks = <String, List<String>>{};
  for (final record in acceptance) {
    if (record is! Map<String, Object?>) {
      throw const HarpySpecException('invalid_scenario', 'acceptance');
    }
    final id = _id(record['id'], 'acceptance.id');
    if (!scenarioIds.add(id)) {
      throw HarpySpecException('duplicate_scenario', id);
    }
    _keys(record, {
      'id',
      'capability',
      'requirement',
      'scenario',
      'checks',
      if (manifestVersion == 2) 'change',
    }, id);
    final scope = manifestVersion == 1
        ? change
        : _id(record['change'], '$id.change');
    if (!changes.contains(scope)) {
      throw HarpySpecException('undeclared_change', '$id:$scope');
    }
    coveredChanges.add(scope);
    final (specPath, requirement, scenario) = _reference(record, scope, id);
    final references = specifications[specPath] ??= _readHeadings(
      await read(specPath),
    );
    if (!references.contains((requirement, scenario))) {
      throw HarpySpecException('unknown_scenario', id);
    }
    if (!selectedReferences.add((specPath, requirement, scenario))) {
      throw HarpySpecException('duplicate_reference', id);
    }
    final checks = _ids(record['checks'], '$id.checks');
    if (checks.isEmpty) throw HarpySpecException('missing_check', id);
    for (final check in checks) {
      final entry = registered[check];
      if (entry == null) {
        throw HarpySpecException('unknown_check', '$id:$check');
      }
      if (entry is! Map<String, Object?>) {
        throw HarpySpecException('invalid_check', check);
      }
      _keys(entry, {'argv', 'covers'}, check);
      final argv = entry['argv'];
      if (argv is! List<Object?> ||
          argv.isEmpty ||
          argv.any((arg) => arg is! String || arg.contains('\x00')) ||
          (argv.first! as String).trim().isEmpty) {
        throw HarpySpecException('invalid_check', check);
      }
      if (!_covers(entry['covers'], check, (specPath, requirement, scenario))) {
        throw HarpySpecException('check_scope_mismatch', '$id:$check');
      }
      usedChecks[check] = argv.cast<String>();
    }
    scenarios.add({
      'id': id,
      if (manifestVersion == 2) 'change': scope,
      'specification': specPath,
      'requirement': requirement,
      'scenario': scenario,
      'checks': checks,
    });
  }
  for (final scope in changes) {
    if (!coveredChanges.contains(scope)) {
      throw HarpySpecException('missing_change_acceptance', scope);
    }
    _checkCoverage(registry, scope, selectedReferences);
  }

  return (
    manifest: manifest,
    plan: {
      'version': 1,
      'manifestVersion': manifestVersion,
      'revision': commit,
      'change': change,
      if (manifestVersion == 2) 'relatedChanges': relatedChanges,
      'policy': policy,
      'permissions': settings,
      'acceptance': scenarios,
      'checks': usedChecks,
      'documents': documents,
    },
  );
}

bool _covers(
  Object? entries,
  String check,
  (String, String, String) reference,
) {
  if (entries is! List<Object?> || entries.isEmpty) {
    throw HarpySpecException('invalid_check', check);
  }
  var found = false;
  for (final item in entries) {
    if (item is! Map<String, Object?>) {
      throw HarpySpecException('invalid_check', check);
    }
    _keys(item, {'change', 'capability', 'requirement', 'scenario'}, check);
    final change = _id(item['change'], '$check.change');
    if (_reference(item, change, check) == reference) found = true;
  }
  return found;
}

(String, String, String) _reference(
  Map<String, Object?> record,
  String change,
  String name,
) {
  final capability = _id(record['capability'], '$name.capability');
  final requirement = _heading(record['requirement'], '$name.requirement');
  final scenario = _heading(record['scenario'], '$name.scenario');
  return (
    'openspec/changes/$change/specs/$capability/spec.md',
    requirement,
    scenario,
  );
}

void _checkCoverage(
  Map<String, Object?> registry,
  String change,
  Set<(String, String, String)> selected,
) {
  if (!registry.containsKey('required')) return;
  final requiredByChange = registry['required'];
  if (requiredByChange is! Map<String, Object?>) {
    throw const HarpySpecException('invalid_registry', 'required');
  }
  if (!requiredByChange.containsKey(change)) return;
  final required = requiredByChange[change];
  if (required is! List<Object?>) {
    throw HarpySpecException('invalid_registry', 'required.$change');
  }
  for (final item in required) {
    if (item is! Map<String, Object?>) {
      throw HarpySpecException('invalid_registry', 'required.$change');
    }
    _keys(item, {'capability', 'requirement', 'scenario'}, 'required.$change');
    final reference = _reference(item, change, 'required.$change');
    if (!selected.contains(reference)) {
      throw HarpySpecException('missing_required_scenario', reference.$3);
    }
  }
}

Future<List<int>?> _gitBytes(String root, List<String> arguments) async {
  try {
    final result = await Process.run(
      'git',
      ['--no-replace-objects', ...arguments],
      workingDirectory: root,
      stdoutEncoding: null,
    );
    return result.exitCode == 0 ? result.stdout as List<int> : null;
  } on ProcessException {
    return null;
  }
}

Future<String?> _git(String root, List<String> arguments) async {
  final bytes = await _gitBytes(root, arguments);
  return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
}

void _checkPath(String filename) {
  final segment = RegExp(r'^[a-zA-Z0-9_.-]+$');
  if (filename
      .split('/')
      .any((part) => part == '.' || part == '..' || !segment.hasMatch(part))) {
    throw HarpySpecException('invalid_document_path', filename);
  }
}

Map<String, Object?> _jsonObject(String source, String name) {
  try {
    requireUniqueJsonKeys(source);
    final result = jsonDecode(source);
    if (result is Map<String, Object?>) return result;
  } on FormatException {
    throw HarpySpecException('invalid_json', name);
  }
  throw HarpySpecException('invalid_json', name);
}

int _version(
  Map<String, Object?> object,
  String name, {
  Set<int> supported = const {1},
}) {
  final value = object['version'];
  if (value is! int || !supported.contains(value)) {
    throw HarpySpecException('unsupported_version', name);
  }
  return value;
}

void _keys(Map<String, Object?> object, Set<String> allowed, String name) {
  for (final key in object.keys) {
    if (!allowed.contains(key)) {
      throw HarpySpecException('unknown_field', '$name:$key');
    }
  }
}

String _id(Object? value, String name) {
  if (value is String && _identifier.hasMatch(value)) return value;
  throw HarpySpecException('invalid_identifier', name);
}

List<String> _ids(Object? value, String name) {
  if (value is! List<Object?>) {
    throw HarpySpecException('invalid_identifier_list', name);
  }
  final ids = <String>{};
  for (final item in value) {
    final id = _id(item, name);
    if (!ids.add(id)) {
      throw HarpySpecException('duplicate_identifier', '$name:$id');
    }
  }
  return ids.toList();
}

String _heading(Object? value, String name) {
  if (value is String && value.trim().isNotEmpty) return value.trim();
  throw HarpySpecException('invalid_heading', name);
}

Set<(String, String)> _readHeadings(String markdown) {
  final reference = <(String, String)>{};
  String? requirement;
  String? fence;
  var active = false;
  final fenceStart = RegExp(r'^\s{0,3}(\x60{3,}|~{3,})');
  final section = RegExp('^#{1,3} ');
  for (final raw in const LineSplitter().convert(markdown)) {
    final line = raw.trimRight();
    if (fence != null) {
      if (line.trimLeft().startsWith(fence)) fence = null;
      continue;
    }
    final start = fenceStart.firstMatch(line);
    if (start != null) {
      fence = start.group(1);
    } else if (line.startsWith('## ')) {
      active =
          line == '## ADDED Requirements' || line == '## MODIFIED Requirements';
      requirement = null;
    } else if (active && line.startsWith('### Requirement: ')) {
      requirement = line.substring('### Requirement: '.length).trim();
    } else if (line.startsWith('#### Scenario: ') && requirement != null) {
      final scenario = line.substring('#### Scenario: '.length).trim();
      if (!reference.add((requirement, scenario))) {
        throw HarpySpecException('ambiguous_scenario', scenario);
      }
    } else if (section.hasMatch(line)) {
      requirement = null;
    }
  }
  return reference;
}
