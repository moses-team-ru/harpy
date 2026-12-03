import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/database/database.dart';
import 'package:mongo_dart/mongo_dart.dart' as mongo;
import 'package:path/path.dart' as path;
import 'package:postgres/postgres.dart' as pg;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// A database file or an environment variable holding a connection URI.
typedef WorkspaceDatabase = ({String engine, String source});

/// A published database port in the local Docker context.
typedef WorkspaceDatabasePort = ({String container, String host, int port});

/// Formats the address for the navigator.
String workspaceDatabasePortLabel(WorkspaceDatabasePort endpoint) =>
    Uri(host: endpoint.host, port: endpoint.port).authority;

/// An inspectable table, view, collection, or key.
typedef WorkspaceDatabaseObject = ({String kind, String name, String? schema});

/// The database navigator and its supplemental metadata.
typedef WorkspaceDatabaseSchema = ({
  List<WorkspaceDatabaseObject> objects,
  List<String> details,
});

/// Columns and rows returned by a bounded read.
typedef WorkspaceDatabaseRows = ({
  List<String> columns,
  List<List<Object?>> rows,
  bool hasMore,
});

/// The maximum number of rows shown for a read.
const workspaceDatabaseRowLimit = 50;

/// Displays a qualified relation name in the database navigator.
String workspaceDatabaseObjectName(WorkspaceDatabaseObject object) =>
    object.schema == null ? object.name : '${object.schema}.${object.name}';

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
Future<WorkspaceDatabaseSchema> inspectWorkspaceDatabase(
  WorkspaceDatabase database, {
  WorkspaceDatabasePort? endpoint,
}) async {
  if (database.engine == 'sqlite') return _inspectSqlite(database.source);
  return _withRemote(
    database,
    endpoint,
    (raw) => switch (database.engine) {
      'postgres' => _inspectPostgres(raw),
      'mysql' => _inspectMysql(raw),
      'mongo' => _inspectMongo(raw),
      'redis' => _inspectRedis(raw),
      _ => throw const FormatException('Unsupported database engine.'),
    },
  );
}

Future<T> _withRemote<T>(
  WorkspaceDatabase database,
  WorkspaceDatabasePort? endpoint,
  Future<T> Function(String) action,
) async {
  final (engine: engine, source: source) = database;
  var raw = source.isEmpty ? null : Platform.environment[source];
  if (source.isNotEmpty && (raw == null || raw.isEmpty)) {
    throw FormatException('Set $source before starting Harpy.');
  }
  if (endpoint != null) {
    if (raw == null) {
      raw = switch (engine) {
        'mongo' => Uri(
          scheme: 'mongodb',
          host: endpoint.host,
          port: endpoint.port,
          path: '/test',
        ).toString(),
        'redis' => Uri(
          scheme: 'redis',
          host: endpoint.host,
          port: endpoint.port,
          path: '/0',
        ).toString(),
        _ => throw const FormatException(
          'Enter the environment variable holding the connection URI.',
        ),
      };
    } else {
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          uri.host.isEmpty ||
          uri.host.contains(',') ||
          uri.scheme == 'mongodb+srv') {
        throw const FormatException(
          'Use a single-host connection URI for the selected container.',
        );
      }
      raw = uri.replace(host: endpoint.host, port: endpoint.port).toString();
    }
  }
  if (raw == null) {
    throw const FormatException('Choose a database connection.');
  }
  try {
    return await action(raw);
  } on Object {
    final label = workspaceDatabaseEngines[engine];
    throw FormatException(
      '$label could not complete the read. Check connectivity, permissions, and schema.',
    );
  }
}

T _withSqlite<T>(String filename, T Function(sqlite.Database) action) {
  if (FileSystemEntity.typeSync(filename) != FileSystemEntityType.file) {
    throw const FormatException('SQLite file does not exist.');
  }
  try {
    final database = sqlite.sqlite3.open(
      filename,
      mode: sqlite.OpenMode.readOnly,
    );
    try {
      database
        ..execute('PRAGMA trusted_schema = OFF')
        ..execute('PRAGMA query_only = ON')
        ..execute('PRAGMA busy_timeout = 1000');
      return action(database);
    } finally {
      database.close();
    }
  } on sqlite.SqliteException {
    throw const FormatException(
      'SQLite rejected the read. Check the query and schema.',
    );
  }
}

WorkspaceDatabaseSchema _inspectSqlite(
  String filename,
) => _withSqlite(filename, (database) {
  final objects = database.select(
    "SELECT name, type FROM sqlite_schema WHERE type IN ('table', 'view') "
    "AND name NOT LIKE 'sqlite_%' ORDER BY name LIMIT 100",
  );
  final hasMigrations = objects.any(
    (object) =>
        object['type'] == 'table' && object['name'] == '_harpy_migrations',
  );
  return (
    objects: [
      for (final object in objects)
        (
          kind: object['type']! as String,
          name: object['name']! as String,
          schema: null,
        ),
    ],
    details: [
      if (hasMigrations) ...[
        'Applied migrations',
        for (final migration in database.select(
          'SELECT version FROM _harpy_migrations ORDER BY version DESC LIMIT 20',
        ))
          "${migration['version']}",
      ],
    ],
  );
});

Future<T> _withPostgres<T>(
  String raw,
  Future<T> Function(pg.TxSession) action,
) async {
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
    return await connection.runTx((session) async {
      await session.execute('SET TRANSACTION READ ONLY');
      return action(session);
    });
  } finally {
    await connection.close();
  }
}

Future<WorkspaceDatabaseSchema> _inspectPostgres(String raw) =>
    _withPostgres(raw, (session) async {
      final objects = await session.execute('''
          SELECT table_type, table_schema, table_name
          FROM information_schema.tables
          WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
          ORDER BY table_schema, table_name
          LIMIT 100
        ''');
      return (
        objects: [
          for (final row in objects)
            (
              kind: row[0]! as String,
              schema: row[1]! as String,
              name: row[2]! as String,
            ),
        ],
        details: const <String>[],
      );
    });

const _metadataTimeout = Duration(seconds: 5);

Future<WorkspaceDatabaseSchema> _inspectMysql(String raw) =>
    _withMysql(raw, (database) async {
      final result = await database.query('''
      SELECT TABLE_TYPE AS kind, TABLE_NAME AS name
      FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = DATABASE()
      ORDER BY TABLE_NAME
      LIMIT 100
    ''');
      return (
        objects: [
          for (final row in result.rows)
            (
              kind: _metadataText(row['kind']),
              name: _metadataText(row['name']),
              schema: null,
            ),
        ],
        details: const <String>[],
      );
    });

Future<T> _withMysql<T>(String raw, Future<T> Function(Database) action) async {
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
    await database.query('START TRANSACTION READ ONLY');
    return await action(database);
  } finally {
    await database.close();
  }
}

String _metadataText(Object? value) => value is List<int>
    ? utf8.decode(value, allowMalformed: true)
    : value.toString();

Future<WorkspaceDatabaseSchema> _inspectMongo(String raw) => _withMongo(raw, (
  database,
) async {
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
  return (
    objects: [
      for (final entry in collections)
        if (entry case {'name': final String name, 'type': final String type})
          (kind: type, name: name, schema: null),
    ],
    details: const <String>[],
  );
});

Future<T> _withMongo<T>(String raw, Future<T> Function(mongo.Db) action) async {
  if (!raw.startsWith('mongodb://') && !raw.startsWith('mongodb+srv://')) {
    throw const FormatException('Use a MongoDB connection URI.');
  }
  final database = await mongo.Db.create(raw).timeout(_metadataTimeout);
  try {
    await database.open().timeout(_metadataTimeout);
    return await action(database);
  } finally {
    await database.close().timeout(_metadataTimeout);
  }
}

Future<WorkspaceDatabaseSchema> _inspectRedis(String raw) =>
    _withRedis(raw, (database, databaseNumber) async {
      final info = await database.getInfo();
      final size = await database.query('DBSIZE');
      final scan = await database.query('SCAN 0 COUNT 100');
      final keys = switch (scan.firstRow?['value']) {
        [_, final List<Object?> keys] => keys,
        _ => const <Object?>[],
      };
      return (
        objects: [
          for (final key in keys.take(100))
            if (key is String) (kind: 'key', name: key, schema: null),
        ],
        details: [
          if (info['version'] case final String version?) 'Version  $version',
          'Database  $databaseNumber',
          if (size.firstRow?['value'] case final int count) 'Keys  $count',
          'Showing the first SCAN page.',
        ],
      );
    });

Future<T> _withRedis<T>(
  String raw,
  Future<T> Function(Database, int) action,
) async {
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
    return await action(database, databaseNumber);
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

/// Creates an editable query for the selected object.
String workspaceDatabaseObjectQuery(
  WorkspaceDatabase database,
  WorkspaceDatabaseObject object,
) => switch (database.engine) {
  'mongo' => '{}',
  'redis' => 'GET ${jsonEncode(object.name)}',
  _ => 'SELECT * FROM ${_quotedRelation(object, database.engine)}',
};

String _quotedIdentifier(String identifier, String engine) {
  final quote = engine == 'mysql' ? '\x60' : '"';
  return '$quote${identifier.replaceAll(quote, '$quote$quote')}$quote';
}

String _quotedRelation(WorkspaceDatabaseObject object, String engine) => [
  if (object.schema case final schema?) _quotedIdentifier(schema, engine),
  _quotedIdentifier(object.name, engine),
].join('.');

const _identifier =
    r'(?:[A-Za-z_][A-Za-z_0-9]*|"(?:[^"]|"")*"|\x60(?:[^\x60]|\x60\x60)*\x60)';
const _literal = r"(?:'(?:[^']|'')*'|-?\d+(?:\.\d+)?|true|false)";
final _readSelect = RegExp(
  '^SELECT\\s+(\\*|$_identifier(?:\\s*,\\s*$_identifier)*)\\s+FROM\\s+'
  '($_identifier)(?:\\s*\\.\\s*($_identifier))?'
  '(?:\\s+WHERE\\s+($_identifier)\\s*(<=|>=|<>|!=|=|<|>)\\s*($_literal))?'
  '(?:\\s+ORDER\\s+BY\\s+($_identifier)(?:\\s+(ASC|DESC))?)?\\s*;?'
  r'$',
  caseSensitive: false,
);
final _sqlIdentifier = RegExp(_identifier);

String _unquoteIdentifier(String value) {
  final first = value[0];
  return first == '"' || first == '\x60'
      ? value.substring(1, value.length - 1).replaceAll('$first$first', first)
      : value;
}

({String sql, List<Object?> parameters}) _select(
  WorkspaceDatabase database,
  WorkspaceDatabaseSchema schema,
  String input,
  int offset,
) {
  final match = _readSelect.firstMatch(input);
  if (match == null) {
    throw const FormatException(
      'Use SELECT columns FROM table, with an optional WHERE comparison and ORDER BY.',
    );
  }
  final first = _unquoteIdentifier(match[2]!);
  final second = match[3];
  final relation = schema.objects
      .where(
        (object) => second == null
            ? object.name == first
            : object.schema == first &&
                  object.name == _unquoteIdentifier(second),
      )
      .toList();
  if (relation.length != 1) {
    throw const FormatException(
      'Use a table or view from the navigator. Qualify ambiguous names.',
    );
  }
  String quote(String input) =>
      _quotedIdentifier(_unquoteIdentifier(input), database.engine);
  final projection = match[1] == '*'
      ? '*'
      : _sqlIdentifier
            .allMatches(match[1]!)
            .map((word) => quote(word[0]!))
            .join(', ');
  final predicate = match[4];
  final orderBy = match[7];
  final direction = match[8]?.toUpperCase() ?? 'ASC';
  final parameters = <Object?>[];
  if (match[6] case final value?) {
    parameters.add(
      value.startsWith("'")
          ? value.substring(1, value.length - 1).replaceAll("''", "'")
          : num.tryParse(value) ?? (value.toLowerCase() == 'true'),
    );
  }
  return (
    sql: [
      'SELECT $projection FROM ${_quotedRelation(relation.single, database.engine)}',
      if (predicate != null) 'WHERE ${quote(predicate)} ${match[5]} ?',
      if (orderBy != null) 'ORDER BY ${quote(orderBy)} $direction',
      'LIMIT ${workspaceDatabaseRowLimit + 1} OFFSET $offset',
    ].join(' '),
    parameters: parameters,
  );
}

WorkspaceDatabaseRows _rows(
  List<String> columns,
  Iterable<List<Object?>> values,
) {
  final rows = values.take(workspaceDatabaseRowLimit + 1).toList();
  return (
    columns: columns,
    rows: rows.take(workspaceDatabaseRowLimit).toList(),
    hasMore: rows.length > workspaceDatabaseRowLimit,
  );
}

WorkspaceDatabaseRows _documentRows(List<Map<String, Object?>> documents) {
  final columns = documents.expand((row) => row.keys).toSet().take(30).toList();
  return _rows(
    columns,
    documents.map((row) => [for (final key in columns) row[key]]),
  );
}

Map<String, Object?> _mongoFilter(String input) {
  Object? decoded;
  try {
    decoded = jsonDecode(input);
  } on FormatException {
    throw const FormatException(
      'Enter a JSON equality filter such as {"status":"open"}.',
    );
  }
  if (decoded is! Map<String, Object?> ||
      decoded.entries.any(
        (entry) =>
            !RegExp(r'^[A-Za-z_][A-Za-z_0-9.]*$').hasMatch(entry.key) ||
            (entry.value != null &&
                entry.value is! num &&
                entry.value is! bool &&
                entry.value is! String),
      )) {
    throw const FormatException(
      'Use JSON field names and literal equality values.',
    );
  }
  return decoded;
}

String _redisKey(String input) {
  final match = RegExp(r'^GET\s+(.+)$', caseSensitive: false).firstMatch(input);
  if (match != null) {
    final key = match[1]!;
    if (!key.startsWith('"') && !RegExp(r'\s').hasMatch(key)) return key;
    try {
      if (jsonDecode(key) case final String decoded) return decoded;
    } on FormatException {
      // Report a consistent query error.
    }
  }
  throw const FormatException(
    'Use GET followed by a key, quoted as JSON if needed.',
  );
}

/// Reads the selected data with a new connection and an enforced result limit.
Future<WorkspaceDatabaseRows> queryWorkspaceDatabase(
  WorkspaceDatabase database,
  WorkspaceDatabaseSchema schema,
  WorkspaceDatabaseObject? object,
  String query, {
  WorkspaceDatabasePort? endpoint,
  int offset = 0,
}) async {
  final input = query.trim();
  switch (database.engine) {
    case 'mongo':
      if (object == null) {
        throw const FormatException(
          'Select a collection before running a query.',
        );
      }
      final filter = _mongoFilter(input);
      return _withRemote(
        database,
        endpoint,
        (raw) => _withMongo(raw, (connection) async {
          final documents = await connection
              .collection(object.name)
              .modernFind(
                filter: filter,
                sort: const {'_id': 1},
                skip: offset == 0 ? null : offset,
                limit: workspaceDatabaseRowLimit + 1,
                rawOptions: {'maxTimeMS': _metadataTimeout.inMilliseconds},
              )
              .take(workspaceDatabaseRowLimit + 1)
              .toList()
              .timeout(_metadataTimeout);
          return _documentRows(documents);
        }),
      );
    case 'redis':
      final key = _redisKey(input);
      return _withRemote(
        database,
        endpoint,
        (raw) => _withRedis(raw, (connection, _) async {
          final type = (await connection.query('TYPE', [
            key,
          ])).firstRow?['value'];
          final value = type == 'string'
              ? ((await connection.query('GETRANGE', [
                  key,
                  0,
                  255,
                ])).firstRow?['value'])
              : null;
          return _rows(
            ['Key', 'Type', 'Value'],
            [
              if (type != 'none') [key, type, value],
            ],
          );
        }),
      );
    default:
      final (:sql, :parameters) = _select(database, schema, input, offset);
      if (database.engine == 'sqlite') {
        return _withSqlite(database.source, (connection) {
          final result = connection.select(sql, [
            for (final value in parameters)
              if (value == true) 1 else if (value == false) 0 else value,
          ]);
          return _rows(result.columnNames, result.rows);
        });
      }
      return _withRemote(database, endpoint, (raw) async {
        if (database.engine == 'postgres') {
          return _withPostgres(raw, (session) async {
            final result = await session.execute(
              parameters.isEmpty ? sql : pg.Sql.indexed(sql, substitution: '?'),
              parameters: parameters.isEmpty ? null : parameters,
            );
            return _rows(
              result.schema.columns
                  .map((column) => column.columnName ?? '')
                  .toList(),
              result,
            );
          });
        }
        return _withMysql(raw, (connection) async {
          final result = await connection.query(sql, parameters);
          return _documentRows(result.rows);
        });
      });
  }
}

/// Finds published TCP ports for supported database engines using local Docker.
Future<List<WorkspaceDatabasePort>> workspaceDatabaseContainerPorts(
  String engine,
) async {
  final port = switch (engine) {
    'postgres' => 5432,
    'mysql' => 3306,
    'mongo' => 27017,
    'redis' => 6379,
    _ => throw const FormatException('Choose a network database first.'),
  };
  final context = await _docker([
    'context',
    'inspect',
    '--format',
    '{{.Endpoints.docker.Host}}',
  ]);
  for (final host in [context.trim(), Platform.environment['DOCKER_HOST']]) {
    if (host != null &&
        !host.startsWith('unix://') &&
        !host.startsWith('npipe://')) {
      throw const FormatException(
        'Use a connection URI for a remote Docker context.',
      );
    }
  }

  final output = await _docker(['ps', '--format', '{{.Names}}\t{{.Ports}}']);
  final matches = <WorkspaceDatabasePort>{};
  final published = RegExp(r'^(.+):(\d+)$');
  for (final line in const LineSplitter().convert(output)) {
    final fields = line.split('\t');
    if (fields.length != 2) continue;
    for (final mapping in fields[1].split(', ')) {
      final parts = mapping.split('->');
      if (parts.length != 2 || parts.last != '$port/tcp') continue;
      final match = published.firstMatch(parts.first);
      if (match == null) continue;
      final address = match[1]!.replaceAll(RegExp(r'[\[\]]'), '');
      final ip = InternetAddress.tryParse(address);
      final publishedPort = int.tryParse(match[2]!);
      if (ip == null ||
          publishedPort == null ||
          publishedPort < 1 ||
          publishedPort > 65535) {
        continue;
      }
      matches.add((
        container: fields.first,
        host: switch (address) {
          '0.0.0.0' => '127.0.0.1',
          '::' => '::1',
          _ => ip.address,
        },
        port: publishedPort,
      ));
    }
  }
  return matches.take(12).toList();
}

Future<String> _docker(List<String> arguments) async {
  late Process docker;
  try {
    docker = await Process.start('docker', arguments);
  } on ProcessException {
    throw const FormatException(
      'Docker CLI unavailable. Check the published port manually.',
    );
  }
  final errors = docker.stderr.drain<void>();
  final output = const Utf8Decoder(
    allowMalformed: true,
  ).bind(docker.stdout).join();
  try {
    final (code, list, _) = await (
      docker.exitCode,
      output,
      errors,
    ).wait.timeout(_metadataTimeout);
    if (code != 0) {
      throw const FormatException(
        'Docker could not discover ports. Check the active context.',
      );
    }
    return list;
  } on TimeoutException {
    docker.kill();
    throw const FormatException(
      'Docker did not respond. Check the active context.',
    );
  }
}

/// A column exposed in the Database navigator.
typedef WorkspaceDatabaseColumn = ({String name, String type});

/// Whether an engine has a relational schema.
bool workspaceDatabaseUsesSql(WorkspaceDatabase database) =>
    const {'sqlite', 'postgres', 'mysql'}.contains(database.engine);

/// Loads column names and types for a relation in the navigator.
Future<List<WorkspaceDatabaseColumn>> describeWorkspaceDatabaseObject(
  WorkspaceDatabase database,
  WorkspaceDatabaseObject object, {
  WorkspaceDatabasePort? endpoint,
}) async {
  if (database.engine == 'sqlite') {
    return _withSqlite(
      database.source,
      (connection) => [
        for (final row in connection.select(
          'SELECT name, type FROM pragma_table_xinfo(?) WHERE hidden != 1 ORDER BY cid',
          [object.name],
        ))
          (name: _metadataText(row['name']), type: _metadataText(row['type'])),
      ],
    );
  }
  if (!workspaceDatabaseUsesSql(database)) return [];
  return _withRemote(database, endpoint, (raw) {
    if (database.engine == 'postgres') {
      return _withPostgres(raw, (session) async {
        final rows = await session.execute(
          pg.Sql.indexed(
            'SELECT column_name, data_type FROM information_schema.columns '
            'WHERE table_schema = ? AND table_name = ? ORDER BY ordinal_position',
            substitution: '?',
          ),
          parameters: [object.schema, object.name],
        );
        return [
          for (final row in rows)
            (name: _metadataText(row[0]), type: _metadataText(row[1])),
        ];
      });
    }
    return _withMysql(raw, (connection) async {
      final result = await connection.query(
        'SELECT COLUMN_NAME AS name, COLUMN_TYPE AS kind FROM information_schema.COLUMNS '
        'WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? ORDER BY ORDINAL_POSITION',
        [object.name],
      );
      return [
        for (final row in result.rows)
          (name: _metadataText(row['name']), type: _metadataText(row['kind'])),
      ];
    });
  });
}

final _selectFrom = RegExp(
  '\\bFROM\\s+($_identifier)(?:\\s*\\.\\s*($_identifier))?',
  caseSensitive: false,
);

/// Finds the relation already named in a query, including text after the cursor.
WorkspaceDatabaseObject? workspaceDatabaseQueryObject(
  WorkspaceDatabaseSchema schema,
  String query,
) {
  final match = _selectFrom.firstMatch(query);
  if (match == null) return null;
  final first = _unquoteIdentifier(match[1]!);
  final second = match[2];
  return schema.objects
      .where(
        (object) => second == null
            ? object.name == first
            : object.schema == first &&
                  object.name == _unquoteIdentifier(second),
      )
      .singleOrNull;
}

/// Formats an identifier for completion without quoting simple names.
String workspaceDatabaseCompletionName(
  WorkspaceDatabase database,
  String name,
) =>
    RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$').hasMatch(name) &&
        !const {
          'select',
          'from',
          'where',
          'order',
          'by',
          'asc',
          'desc',
        }.contains(name.toLowerCase())
    ? name
    : _quotedIdentifier(name, database.engine);
