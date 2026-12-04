import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Optional project-owned declarations consumed by offline inspection.
const harpyProjectManifest = 'harpy.project.json';

/// Encodes the declarations that accompany a generated application.
String scaffoldProjectManifest(Iterable<String> getRoutes) =>
    const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': 1,
      'routes': [
        for (final route in getRoutes)
          {'method': 'GET', 'path': route, 'source': 'lib/main.dart'},
      ],
      'migrations': <String>[],
    });

/// Reads bounded route and migration declarations without loading app code.
Map<String, Object> inspectProjectDeclarations(
  String root,
  List<String> diagnostics,
) {
  final manifest = _readManifest(root, diagnostics);
  return {
    'routes': _describe(
      manifest,
      'routes',
      diagnostics,
      (entry) => _routeDeclaration(root, entry, diagnostics),
    ),
    'migrations': _describe(
      manifest,
      'migrations',
      diagnostics,
      (entry) => _migrationDeclaration(root, entry, diagnostics),
    ),
  };
}

const _maxManifestSize = 64 * 1024;
final _fileSegment = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$');
final _routePath = RegExp(r'^/[a-zA-Z0-9_/:{}.*%~-]*$');
const _httpMethods = {
  'GET',
  'POST',
  'PUT',
  'PATCH',
  'DELETE',
  'HEAD',
  'OPTIONS',
};

Map<String, Object?>? _readManifest(String root, List<String> diagnostics) {
  final file = File(path.join(root, harpyProjectManifest));
  try {
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      diagnostics.add('project_manifest_unavailable');
      return null;
    }
    final handle = file.openSync();
    try {
      final bytes = handle.readSync(_maxManifestSize + 1);
      if (bytes.length > _maxManifestSize) {
        diagnostics.add('project_manifest_too_large');
        return null;
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, Object?> && decoded['schemaVersion'] == 1) {
        return decoded;
      }
      diagnostics.add('project_manifest_invalid');
    } finally {
      handle.closeSync();
    }
  } on FormatException {
    diagnostics.add('project_manifest_invalid');
  } on FileSystemException {
    diagnostics.add('project_manifest_unavailable');
  }
  return null;
}

Map<String, Object> _describe(
  Map<String, Object?>? manifest,
  String key,
  List<String> diagnostics,
  Object? Function(Object? entry) read,
) {
  final entries = manifest?[key];
  if (entries is! List<Object?>) {
    if (manifest?.containsKey(key) ?? false) {
      diagnostics.add('${key}_declaration_invalid');
    }
    return {'availability': 'unavailable'};
  }
  return {
    'availability': 'partial',
    'source': harpyProjectManifest,
    'entries': [
      for (final entry in entries)
        if (read(entry) case final item?) item,
    ],
  };
}

Map<String, String>? _routeDeclaration(
  String root,
  Object? entry,
  List<String> diagnostics,
) {
  if (entry
      case {
        'method': final String method,
        'path': final String route,
        'source': final String source,
      }
      when _httpMethods.contains(method) &&
          _routePath.hasMatch(route) &&
          _declaredPath(source, {'.dart'})) {
    if (_isWorkspaceFile(root, source)) {
      return {'method': method, 'path': route, 'source': source};
    }
    diagnostics.add('route_source_unavailable');
    return null;
  }
  diagnostics.add('route_declaration_invalid');
  return null;
}

String? _migrationDeclaration(
  String root,
  Object? entry,
  List<String> diagnostics,
) {
  if (entry is String && _declaredPath(entry, {'.dart', '.sql'})) {
    if (_isWorkspaceFile(root, entry)) return entry;
    diagnostics.add('migration_source_unavailable');
    return null;
  }
  diagnostics.add('migration_declaration_invalid');
  return null;
}

bool _declaredPath(String value, Set<String> extensions) =>
    extensions.contains(path.posix.extension(value)) &&
    value.split('/').every(_fileSegment.hasMatch);

bool _isWorkspaceFile(String root, String relative) {
  final parts = relative.split('/');
  var current = root;
  for (final (index, part) in parts.indexed) {
    current = path.join(current, part);
    final expected = index == parts.length - 1
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    try {
      if (FileSystemEntity.typeSync(current, followLinks: false) != expected) {
        return false;
      }
    } on FileSystemException {
      return false;
    }
  }
  return true;
}
