import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:harpy/src/security/unique_json.dart';
import 'package:path/path.dart' as path;

part 'resource_evolution.dart';
part 'resource_templates.dart';

final _resourceIdentifier = RegExp(r'^[a-z][a-z0-9_]{0,39}$');

/// Plans, generates, adopts or upgrades a Harpy resource recipe.
int runResourceCommand(List<String> arguments, {required String root}) {
  if (arguments.firstOrNull == 'adopt' || arguments.firstOrNull == 'upgrade') {
    return _evolveResource(arguments, root);
  }
  if (arguments case [
    final operation,
    final declaration,
  ] when operation == 'plan' || operation == 'apply') {
    try {
      final project = Directory(root).resolveSymbolicLinksSync();
      if (_targetState(project, 'pubspec.yaml') != _PathState.file) {
        throw const FormatException(
          'Run resource generation from a Dart project root.',
        );
      }
      final definition = _definition(project, declaration);
      final plan = _ResourcePlan(project, definition);
      final conflicts = plan.files.any((file) => file.action == 'conflict');
      if (operation == 'apply' && !conflicts) plan.apply();
      stdout.writeln(
        jsonEncode({
          'version': 1,
          'resource': definition.name,
          'applied': operation == 'apply' && !conflicts,
          'declarations': {
            'routes': [
              for (final route in [
                '/api/${definition.name}',
                '/${definition.name}',
              ])
                {
                  'method': 'GET',
                  'path': route,
                  'source': 'lib/resources/${definition.name}/routes.dart',
                },
            ],
            'migrations': ['lib/resources/${definition.name}/migration.dart'],
          },
          'files': [
            for (final file in plan.files)
              {
                'path': file.relative,
                'action': file.action,
                'sha256': sha256.convert(utf8.encode(file.content)).toString(),
              },
          ],
        }),
      );
      return conflicts ? 1 : 0;
    } on FormatException catch (error) {
      stderr.writeln(error.message);
      return 1;
    } on FileSystemException {
      stderr.writeln('Unable to read or write the resource files.');
      return 1;
    }
  }
  stderr.writeln(
    'Usage: harpy resource <plan|apply|adopt|upgrade> <declaration.json>',
  );
  return 64;
}

typedef _ResourceDefinition = ({String name, List<String> fields});
typedef _ResourceFile = ({String relative, String content, String action});

_ResourceDefinition _definition(String root, String input) {
  final absolute = path.normalize(
    path.isAbsolute(input) ? input : path.join(root, input),
  );
  if (!path.isWithin(root, absolute) ||
      path.extension(absolute) != '.json' ||
      _targetState(root, path.relative(absolute, from: root)) !=
          _PathState.file) {
    throw const FormatException(
      'Choose a JSON declaration file inside the project.',
    );
  }

  Object? decoded;
  final file = File(absolute).openSync();
  try {
    const limit = 16 * 1024;
    final bytes = file.readSync(limit + 1);
    if (bytes.length > limit) {
      throw const FormatException('Resource declaration exceeds 16 KiB.');
    }
    try {
      final source = utf8.decode(bytes);
      requireUniqueJsonKeys(source);
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException(
        'Resource declaration is not valid UTF-8 JSON.',
      );
    }
  } finally {
    file.closeSync();
  }

  if (decoded
      case {'name': final String name, 'fields': final List<Object?> fields}
      when decoded is Map<String, Object?> &&
          decoded.length == 2 &&
          _resourceIdentifier.hasMatch(name) &&
          !name.startsWith('sqlite_') &&
          fields.isNotEmpty &&
          fields.length <= 8 &&
          fields.every(
            (field) =>
                field is String &&
                _resourceIdentifier.hasMatch(field) &&
                field != 'id' &&
                field != 'tenant_id',
          ) &&
          fields.toSet().length == fields.length) {
    return (name: name, fields: fields.cast<String>());
  }
  throw const FormatException(
    'Declare a lowercase resource name and 1–8 distinct text fields. id and tenant_id are reserved.',
  );
}

enum _PathState { missing, file, blocked }

_PathState _targetState(String root, String relative) {
  final segments = path.split(relative);
  var candidate = root;
  for (final (index, segment) in segments.indexed) {
    candidate = path.join(candidate, segment);
    final type = FileSystemEntity.typeSync(candidate, followLinks: false);
    if (type == FileSystemEntityType.notFound) return _PathState.missing;
    if (index == segments.length - 1) {
      return type == FileSystemEntityType.file
          ? _PathState.file
          : _PathState.blocked;
    }
    if (type != FileSystemEntityType.directory) return _PathState.blocked;
  }
  return _PathState.blocked;
}

class _ResourcePlan {
  _ResourcePlan(this.root, _ResourceDefinition definition)
    : files = [
        for (final entry in _generatedResource(definition, 1).entries)
          (
            relative: entry.key,
            content: entry.value,
            action: _action(root, entry.key, entry.value),
          ),
      ];

  final String root;
  final List<_ResourceFile> files;

  void apply() {
    final createdFiles = <_ResourceFile>[];
    final createdDirectories = <Directory>[];
    try {
      for (final file in files) {
        if (_action(root, file.relative, file.content) != file.action) {
          throw const FormatException(
            'Resource destinations changed during generation. Run plan again.',
          );
        }
        if (file.action != 'create') continue;
        final target = File(path.join(root, file.relative));
        _createParents(target.parent, createdDirectories);
        target.createSync(exclusive: true);
        createdFiles.add(file);
        target.writeAsStringSync(file.content, flush: true);
      }
    } on Object {
      createdFiles.reversed.forEach(_removeGeneratedFile);
      for (final directory in createdDirectories.reversed) {
        if (FileSystemEntity.typeSync(directory.path, followLinks: false) ==
                FileSystemEntityType.directory &&
            directory.resolveSymbolicLinksSync() == directory.path &&
            directory.listSync().isEmpty) {
          directory.deleteSync();
        }
      }
      rethrow;
    }
  }

  void _removeGeneratedFile(_ResourceFile file) {
    if (_targetState(root, file.relative) != _PathState.file) return;
    final target = File(path.join(root, file.relative));
    final expected = utf8.encode(file.content);
    final handle = target.openSync();
    try {
      final written = handle.readSync(expected.length + 1);
      // Only remove complete or partial output from this generation.
      if (written.length > expected.length ||
          !const ListEquality<int>().equals(
            written,
            expected.sublist(0, written.length),
          )) {
        return;
      }
    } finally {
      handle.closeSync();
    }
    target.deleteSync();
  }

  void _createParents(Directory directory, List<Directory> created) {
    if (directory.path == root) return;
    _createParents(directory.parent, created);
    final type = FileSystemEntity.typeSync(directory.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      directory.createSync();
      created.add(directory);
    } else if (type != FileSystemEntityType.directory) {
      throw const FormatException(
        'A resource directory changed during generation.',
      );
    }
  }

  static String _action(String root, String relative, String content) {
    switch (_targetState(root, relative)) {
      case _PathState.missing:
        return 'create';
      case _PathState.blocked:
        return 'conflict';
      case _PathState.file:
        final expected = utf8.encode(content);
        final file = File(path.join(root, relative)).openSync();
        try {
          if (file.lengthSync() == expected.length &&
              const ListEquality<int>().equals(
                file.readSync(expected.length),
                expected,
              )) {
            return 'unchanged';
          }
        } finally {
          file.closeSync();
        }
    }
    return 'conflict';
  }
}
