import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/database/postgres_schema.dart';

/// Handles metadata-only schema inspection and offline comparison.
Future<int> runSchemaCommand(List<String> arguments) async {
  try {
    switch (arguments) {
      case ['inspect', final variable, ...final schemas]
          when schemas.isNotEmpty &&
              RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(variable):
        final uri = Platform.environment[variable];
        if (uri == null || uri.isEmpty) {
          throw const FormatException(
            'Set the PostgreSQL URI environment variable first.',
          );
        }
        stdout.writeln(
          jsonEncode(await inspectPostgresSchema(uri, schemas: schemas)),
        );
        return 0;
      case ['compare', final baseline, final proposed]:
        stdout.writeln(
          jsonEncode(
            comparePostgresSchemas(
              await _readSnapshot(baseline),
              await _readSnapshot(proposed),
            ),
          ),
        );
        return 0;
      default:
        stderr.writeln(
          'Usage: harpy schema inspect <DSN_ENV> <schema>...\n'
          '       harpy schema compare <baseline.json> <proposed.json>',
        );
        return 64;
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
}

Future<Object?> _readSnapshot(String path) async {
  const limit = 16 * 1024 * 1024;
  try {
    final file = await File(path).open();
    try {
      final bytes = await file.read(limit + 1);
      if (bytes.length > limit) {
        throw const FormatException(
          'Snapshot exceeds the 16 MiB comparison limit.',
        );
      }
      try {
        return jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw const FormatException('Snapshot is not valid UTF-8 JSON.');
      }
    } finally {
      await file.close();
    }
  } on FileSystemException {
    throw const FormatException('Unable to read a snapshot file.');
  }
}
