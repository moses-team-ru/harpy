import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart';

/// A database file or an environment variable holding a connection URI.
typedef WorkspaceDatabase = ({String engine, String source});

/// Validates connection references without resolving or persisting credentials.
WorkspaceDatabase? workspaceDatabase(String engine, String source) {
  if (engine == 'sqlite' && path.isAbsolute(source)) {
    return (engine: engine, source: source);
  }
  if (engine == 'postgres' &&
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(source)) {
    return (engine: engine, source: source);
  }
  return null;
}

/// Reads a bounded SQLite schema preview with a read-only handle.
String inspectSqlite(String filename) {
  if (FileSystemEntity.typeSync(filename) != FileSystemEntityType.file) {
    throw const FormatException('SQLite file does not exist.');
  }
  try {
    final database = sqlite3.open(filename, mode: OpenMode.readOnly);
    try {
      database
        ..execute('PRAGMA trusted_schema = OFF')
        ..execute('PRAGMA busy_timeout = 1000');
      final objects = database.select(
        "SELECT name, type FROM sqlite_schema WHERE type IN ('table', 'view') "
        "AND name NOT LIKE 'sqlite_%' ORDER BY name LIMIT 100",
      );
      final hasMigrations = objects.any((object) =>
          object['type'] == 'table' && object['name'] == '_harpy_migrations');
      return [
        'SQLite · read-only',
        '',
        if (objects.isEmpty) 'No tables or views found.',
        for (final object in objects) "${object['type']}  ${object['name']}",
        if (hasMigrations) ...[
          '',
          'Applied migrations',
          for (final migration in database.select(
            'SELECT version FROM _harpy_migrations ORDER BY version DESC LIMIT 20',
          ))
            "${migration['version']}",
        ],
      ].join('\n');
    } finally {
      database.dispose();
    }
  } on SqliteException {
    throw const FormatException('Unable to inspect this SQLite database.');
  }
}

/// Inspects visible tables and views using a dedicated PostgreSQL connection.
Future<String> inspectPostgres(String variable) async {
  final raw = Platform.environment[variable];
  if (raw == null || raw.isEmpty) {
    throw FormatException('Set $variable before starting Harpy.');
  }

  try {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !const {'postgres', 'postgresql'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.pathSegments.length != 1 ||
        uri.pathSegments.single.isEmpty ||
        uri.userInfo.isEmpty ||
        uri.hasFragment) {
      throw const FormatException('Set a valid PostgreSQL connection URI.');
    }

    final options = uri.queryParametersAll;
    final sslMode = options['sslmode']?.singleOrNull ?? 'verify-full';
    final local = const {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
    if (options.keys.any((key) => key != 'sslmode') ||
        (options['sslmode']?.length ?? 0) > 1 ||
        (sslMode != 'verify-full' && !(local && sslMode == 'disable'))) {
      throw const FormatException(
        'Use sslmode=verify-full, or sslmode=disable on loopback.',
      );
    }

    final userInfo = uri.userInfo.split(':');
    final connection = await pg.Connection.open(
      pg.Endpoint(
        host: uri.host,
        port: uri.hasPort ? uri.port : 5432,
        database: uri.pathSegments.single,
        username: Uri.decodeComponent(userInfo.first),
        password: userInfo.length == 1
            ? null
            : Uri.decodeComponent(userInfo.skip(1).join(':')),
      ),
      settings: pg.ConnectionSettings(
        applicationName: 'harpy-workspace',
        sslMode:
            sslMode == 'disable' ? pg.SslMode.disable : pg.SslMode.verifyFull,
        connectTimeout: const Duration(seconds: 5),
        queryTimeout: const Duration(seconds: 5),
      ),
    );
    try {
      final objects = await connection.runTx((session) async {
        await session.execute('SET TRANSACTION READ ONLY');
        return session.execute('''
          SELECT table_type, table_schema, table_name
          FROM information_schema.tables
          WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
          ORDER BY table_schema, table_name
          LIMIT 100
        ''');
      });
      return [
        'PostgreSQL · read-only',
        '',
        if (objects.isEmpty) 'No visible tables or views found.',
        for (final object in objects) '${object[0]}  ${object[1]}.${object[2]}',
      ].join('\n');
    } finally {
      await connection.close();
    }
  } on Exception {
    throw const FormatException(
      'Unable to inspect PostgreSQL. Check connectivity, permissions, and TLS.',
    );
  }
}
