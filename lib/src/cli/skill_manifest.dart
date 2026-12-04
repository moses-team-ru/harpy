import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/cli/harpy_skill_content.dart';
import 'package:path/path.dart' as path;

const _prefix = '<!-- harpy-skill ';
const _suffix = ' -->';
const _maxBytes = 128 * 1024;

/// Metadata for the immutable workflow distributed with this package.
Map<String, Object?>? bundledSkillManifest(String name, String packageVersion) {
  final content = harpySkillContent[name];
  if (content == null) return null;
  final digest = sha256.convert(utf8.encode(content)).toString();
  return {
    'schemaVersion': 1,
    'id': name,
    'revision': digest,
    'sha256': digest,
    'frameworkVersion': packageVersion,
    'source': 'installed',
  };
}

/// Reports the relationship between a workspace copy and the installed skill.
Map<String, Object?>? inspectBundledSkill(
  String root,
  String name,
  String packageVersion,
) {
  final installed = bundledSkillManifest(name, packageVersion);
  if (installed == null) return null;
  final result = {
    'installed': installed,
    'path': path.join('.harpy', 'skills', '$name.md'),
  };
  try {
    final copy = _inspect(root, name, installed);
    return {
      ...result,
      'status': copy.status,
      if (copy.expected != null) 'expectedCopy': copy.expected,
    };
  } on FileSystemException {
    return {...result, 'status': 'unavailable'};
  } on FormatException {
    return {...result, 'status': 'invalid_manifest'};
  }
}

/// Applies a reviewed installed version over a matching managed copy.
void applyBundledSkill(
  String root,
  String name,
  String packageVersion, {
  required String expectedCopy,
}) {
  final installed = bundledSkillManifest(name, packageVersion);
  if (installed == null) throw const FormatException('Unknown Harpy skill.');
  final canonical = Directory(root).resolveSymbolicLinksSync();
  final directory = _skillDirectory(canonical, create: true)!;
  final lockPath = path.join(directory.path, '.apply.lock');
  final state = _type(lockPath);
  if (state != FileSystemEntityType.notFound &&
      state != FileSystemEntityType.file) {
    throw const FormatException('Harpy skill lock is unavailable.');
  }
  final lock = File(lockPath).openSync(mode: FileMode.append);
  try {
    lock.lockSync();
    final existing = _inspect(canonical, name, installed);
    if (existing.expected != expectedCopy ||
        ![
          'missing',
          'current',
          'stale',
          'incompatible',
        ].contains(existing.status)) {
      throw const FormatException(
        'Skill copy changed or is unmanaged. Review it before applying.',
      );
    }
    if (existing.status == 'current') return;
    final staging = directory.createTempSync('.skill-');
    try {
      final next = File(path.join(staging.path, 'content'))
        ..writeAsStringSync(
          '$_prefix${jsonEncode(installed)}$_suffix\n${harpySkillContent[name]}',
          flush: true,
        );
      if (_inspect(canonical, name, installed) != existing) {
        throw const FormatException('Skill copy changed during application.');
      }
      next.renameSync(path.join(directory.path, '$name.md'));
    } finally {
      staging.deleteSync(recursive: true);
    }
  } finally {
    lock.closeSync();
  }
}

({String status, String? expected}) _inspect(
  String root,
  String name,
  Map<String, Object?> installed,
) {
  final directory = _skillDirectory(root);
  if (directory == null) return (status: 'missing', expected: 'missing');
  final filename = path.join(directory.path, '$name.md');
  final kind = _type(filename);
  if (kind == FileSystemEntityType.notFound) {
    return (status: 'missing', expected: 'missing');
  }
  if (kind != FileSystemEntityType.file) {
    return (status: 'unavailable', expected: null);
  }
  final file = File(filename).openSync();
  late final List<int> bytes;
  try {
    bytes = file.readSync(_maxBytes + 1);
    if (bytes.length > _maxBytes) {
      throw const FormatException('Skill copy too large.');
    }
  } finally {
    file.closeSync();
  }
  final text = utf8.decode(bytes);
  final lineEnd = text.indexOf('\n');
  final first = lineEnd < 0 ? text : text.substring(0, lineEnd);
  if (!first.startsWith(_prefix)) return (status: 'untracked', expected: null);
  if (!first.endsWith(_suffix) || lineEnd < 0 || lineEnd > 4096) {
    return (status: 'invalid_manifest', expected: null);
  }
  final source = first.substring(_prefix.length, first.length - _suffix.length);
  final manifest = jsonDecode(source);
  if (manifest is! Map<String, Object?> ||
      manifest['id'] != installed['id'] ||
      manifest['schemaVersion'] != installed['schemaVersion']) {
    return (status: 'invalid_manifest', expected: null);
  }
  final digest = sha256
      .convert(utf8.encode(text.substring(lineEnd + 1)))
      .toString();
  if (digest != manifest['sha256']) return (status: 'modified', expected: null);
  final expected = sha256.convert(bytes).toString();
  if (manifest['frameworkVersion'] != installed['frameworkVersion']) {
    return (status: 'incompatible', expected: expected);
  }
  if (digest != installed['sha256'] ||
      manifest['revision'] != installed['revision']) {
    return (status: 'stale', expected: expected);
  }
  return (status: 'current', expected: expected);
}

Directory? _skillDirectory(String root, {bool create = false}) {
  var dir = Directory(root);
  for (final segment in ['.harpy', 'skills']) {
    dir = Directory(path.join(dir.path, segment));
    var kind = _type(dir.path);
    if (kind == FileSystemEntityType.notFound) {
      if (!create) return null;
      dir.createSync();
      kind = _type(dir.path);
    }
    if (kind != FileSystemEntityType.directory) {
      throw const FileSystemException(
        'Workspace skill directory is unavailable.',
      );
    }
  }
  return dir;
}

FileSystemEntityType _type(String name) =>
    FileSystemEntity.typeSync(name, followLinks: false);
