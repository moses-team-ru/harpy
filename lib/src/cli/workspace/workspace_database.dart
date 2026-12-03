import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/database/database.dart';
import 'package:mongo_dart/mongo_dart.dart' as mongo;
import 'package:path/path.dart' as path;
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' hide Database;

/// A database file or an environment variable holding a connection URI.
typedef WorkspaceDatabase = ({String engine, String source});

/// Connection engines and labels shown by the workspace inspector.
const workspaceDatabaseEngines = {
  'sqlite': 'SQLite',
  'postgres': 'PostgreSQL',
  'mysql': 'MySQL',
  'mongo': 'MongoDB',
  'redis': 'Redis',
};

/// Validates connection references without resolving or persisting credentials.
WorkspaceDatabase? workspaceDatabase(String engine, String source) {
  if (engine == 'sqlite' && path.isAbsolute(source)) {
    return (engine: engine, source: source);
  }
  final normalized = switch (engine) {
    'postgresql' => 'postgres',
    'mongodb' => 'mongo',
    _ => engine,
  };
  if (normalized != 'sqlite' &&
      workspaceDatabaseEngines.containsKey(normalized) &&
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(source)) {
    return (engine: normalized, source: source);
  }
  return null;
}

/// Opens a dedicated connection and returns bounded database metadata.
Future<String> inspectWorkspaceDatabase(WorkspaceDatabase database) async {
  final (engine: engine, source: source) = database;
  if (engine == 'sqlite') return inspectSqlite(source);
  final raw = Platform.environment[source];
  if (raw == null || raw.isEmpty) {
    throw FormatException('Set $source before starting Harpy.');
  }
  if (engine == 'postgres') return _inspectPostgres(raw);

  final label = workspaceDatabaseEngines[engine]!;
  try {
    final rows = switch (engine) {
      'mysql' => await _inspectMysql(raw),
      'mongo' => await _inspectMongo(raw),
      'redis' => await _inspectRedis(raw),
      _ => throw const FormatException('Unsupported database engine.'),
    };
    return [
      '$label · read-only',
      '',
      if (rows.isEmpty) 'No visible objects found.',
      ...rows,
    ].join('\n');
  } on Object {
    throw FormatException(
      'Unable to inspect $label. Check the URI, connectivity, and permissions.',
    );
  }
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
      final hasMigrations = objects.any(
        (object) =>
            object['type'] == 'table' && object['name'] == '_harpy_migrations',
      );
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
      database.close();
    }
  } on SqliteException {
    throw const FormatException('Unable to inspect this SQLite database.');
  }
}

Future<String> _inspectPostgres(String raw) async {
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
        sslMode: sslMode == 'disable'
            ? pg.SslMode.disable
            : pg.SslMode.verifyFull,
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

const _metadataTimeout = Duration(seconds: 5);

Future<List<String>> _inspectMysql(String raw) async {
  final endpoint = _networkUri(raw, {'mysql', 'mysqls'});
  final config = _networkConfig(endpoint, 'mysql');
  final databaseName = endpoint.pathSegments.singleOrNull;
  if (databaseName == null ||
      databaseName.isEmpty ||
      config['username'] == null) {
    throw const FormatException('MySQL requires a user and database name.');
  }
  final database = await Database.connect({
    ...config,
    'database': databaseName,
    'timeout': _metadataTimeout.inSeconds,
    'useSSL': endpoint.scheme == 'mysqls',
  });
  try {
    final result = await database.query('''
      SELECT TABLE_TYPE AS kind, TABLE_NAME AS name
      FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = DATABASE()
      ORDER BY TABLE_NAME
      LIMIT 100
    ''');
    return [
      for (final row in result.rows)
        '${_metadataText(row['kind'])}  ${_metadataText(row['name'])}',
    ];
  } finally {
    await database.close();
  }
}

String _metadataText(Object? value) => value is List<int>
    ? utf8.decode(value, allowMalformed: true)
    : value.toString();

Future<List<String>> _inspectMongo(String raw) async {
  if (!raw.startsWith('mongodb://') && !raw.startsWith('mongodb+srv://')) {
    throw const FormatException('Use a MongoDB connection URI.');
  }
  final database = await mongo.Db.create(raw).timeout(_metadataTimeout);
  try {
    await database.open().timeout(_metadataTimeout);
    final collections = await database
        .modernListCollections(
          rawOptions: {
            'nameOnly': true,
            'authorizedCollections': true,
            'maxTimeMS': _metadataTimeout.inMilliseconds,
          },
        )
        .take(100)
        .toList()
        .timeout(_metadataTimeout);
    return [
      for (final entry in collections)
        if (entry case {'name': final String name, 'type': final String type})
          '$type  $name',
    ];
  } finally {
    await database.close().timeout(_metadataTimeout);
  }
}

Future<List<String>> _inspectRedis(String raw) async {
  final endpoint = _networkUri(raw, {'redis', 'rediss'});
  final index = endpoint.pathSegments.singleOrNull;
  final databaseNumber = index == null || index.isEmpty ? 0 : int.parse(index);
  final database = await Database.connect({
    ..._networkConfig(endpoint, 'redis'),
    'database': databaseNumber,
    'connectTimeout': _metadataTimeout.inSeconds,
    'queryTimeout': _metadataTimeout.inSeconds,
    'useSSL': endpoint.scheme == 'rediss',
  });
  try {
    final info = await database.getInfo();
    final size = await database.query('DBSIZE');
    return [
      if (info['version'] case final String version?) 'Version  $version',
      'Database  $databaseNumber',
      if (size.firstRow?['value'] case final int count) 'Keys  $count',
    ];
  } finally {
    await database.close();
  }
}

Uri _networkUri(String value, Set<String> schemes) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !schemes.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.pathSegments.length > 1) {
    throw const FormatException('Invalid database connection URI.');
  }
  return uri;
}

Map<String, Object> _networkConfig(Uri uri, String type) {
  final credentials = uri.userInfo.split(':');
  return {
    'type': type,
    'host': uri.host,
    if (uri.hasPort) 'port': uri.port,
    if (credentials.first.isNotEmpty)
      'username': Uri.decodeComponent(credentials.first),
    if (credentials.length > 1)
      'password': Uri.decodeComponent(credentials.skip(1).join(':')),
  };
}
