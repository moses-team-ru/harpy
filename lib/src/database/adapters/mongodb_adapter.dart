import 'dart:async';

import 'package:collection/collection.dart';
import 'package:harpy/src/database/database_connection.dart';
import 'package:mongo_dart/mongo_dart.dart' as mongo;

/// MongoDB database connection implementation using mongo_dart package
class MongoDBAdapter implements DatabaseConnection {
  MongoDBAdapter._(this.config, this._db);

  /// Factory method to create and connect a MongoDB database connection
  static Future<MongoDBAdapter> create(Map<String, dynamic> config) async {
    try {
      final uri = config['uri'] as String? ?? _connectionUri(config);
      final db = await mongo.Db.create(uri);
      try {
        await db.open();
        return MongoDBAdapter._(config, db);
      } on Object {
        await db.close();
        rethrow;
      }
    } on Object {
      throw const ConnectionException('Could not connect to MongoDB');
    }
  }

  static String _connectionUri(Map<String, dynamic> config) {
    final endpoint = Uri(
      host: config['host'] as String? ?? 'localhost',
      port: config['port'] as int? ?? 27017,
      pathSegments: [config['database'] as String],
    );
    final username = config['username'] as String?;
    final password = config['password'] as String?;
    if ((username == null) != (password == null)) {
      throw const ConnectionException(
        'MongoDB requires both username and password',
      );
    }
    final auth = username == null
        ? ''
        : '${Uri.encodeComponent(username)}:${Uri.encodeComponent(password!)}@';
    return 'mongodb://$auth${endpoint.authority}${endpoint.path}';
  }

  @override
  final Map<String, dynamic> config;

  final mongo.Db _db;
  bool _isConnected = true; // Already connected after creation

  @override
  bool get isConnected => _isConnected && _db.isConnected;

  @override
  Future<void> connect() async {
    // MongoDB connection is already established in factory
    if (!_isConnected || !_db.isConnected) {
      throw const ConnectionException(
        'Cannot reconnect closed MongoDB connection. Create a new instance.',
      );
    }
  }

  @override
  Future<void> disconnect() async {
    if (_isConnected && _db.isConnected) {
      await _db.close();
      _isConnected = false;
    }
  }

  @override
  Future<DatabaseResult> execute(
    String query, [
    List<Object?>? parameters,
  ]) async {
    if (!isConnected) {
      throw const ConnectionException('Database connection is not active');
    }

    final parts = query.trim().split(RegExp(r'\s+'));
    final syntax = parts.map((part) => part.toUpperCase()).toList();
    final args = parameters ?? const <Object?>[];

    try {
      switch (syntax) {
        case ['SELECT', '*', 'FROM', _] when args.isEmpty:
          return await _find(parts[3], {});
        case ['SELECT', '*', 'FROM', _, 'WHERE', '?'] when args.length == 1:
          return await _find(parts[3], _document(args.first));
        case ['INSERT', 'INTO', _, 'VALUES', '(?)'] when args.length == 1:
          final result = await _db
              .collection(parts[2])
              .insertOne(_document(args.first));
          return _writeResult(result, affected: 1, insertId: result.id);
        case ['UPDATE', _, 'SET', '?', 'WHERE', '?'] when args.length == 2:
          final result = await _db.collection(parts[1]).updateMany(
            _document(args[1]),
            {r'$set': _document(args.first)},
          );
          return _writeResult(result, affected: result.nModified);
        case ['DELETE', 'FROM', _, 'WHERE', '?'] when args.length == 1:
          final result = await _db
              .collection(parts[2])
              .deleteMany(_document(args.first));
          return _writeResult(result, affected: result.nRemoved);
        default:
          throw const QueryException('Unsupported MongoDB query syntax');
      }
    } on QueryException {
      rethrow;
    } on Object catch (_, stackTrace) {
      Error.throwWithStackTrace(
        const QueryException('MongoDB query failed'),
        stackTrace,
      );
    }
  }

  Future<DatabaseResult> _find(
    String collection,
    Map<String, Object?> filter,
  ) async => MongoDBResult(
    affectedRows: 0,
    insertId: null,
    rows: await _db.collection(collection).find(filter).toList(),
  );

  static Map<String, Object?> _document(Object? value) {
    if (value is Map<String, Object?> && value.isNotEmpty) {
      return Map.of(value);
    }
    throw const QueryException(
      'MongoDB requires a nonempty document parameter',
    );
  }

  static DatabaseResult _writeResult(
    mongo.WriteResult result, {
    required int affected,
    Object? insertId,
  }) {
    if (!result.isSuccess) throw const QueryException('MongoDB write failed');
    return MongoDBResult(affectedRows: affected, insertId: insertId, rows: []);
  }

  @override
  Future<DatabaseTransaction?> beginTransaction() async => null;

  @override
  Future<bool> ping() async {
    if (!isConnected) return false;
    try {
      final result = await _db.runCommand(<String, Object>{'ping': 1});
      return result['ok'] == 1;
    } on Object {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> getDatabaseInfo() async {
    final Map<String, Object> buildInfoCmd = <String, Object>{'buildInfo': 1};
    final Map<String, dynamic> buildInfo = await _db.runCommand(buildInfoCmd);
    final List<String?> collections = await _db.getCollectionNames();

    return <String, dynamic>{
      'type': 'mongodb',
      'version': buildInfo['version'],
      'host': config['host'],
      'database': _db.databaseName,
      'collections': collections,
      'connected': isConnected,
    };
  }
}

/// MongoDB database result implementation
class MongoDBResult implements DatabaseResult {
  /// Create a new MongoDB result
  const MongoDBResult({
    required this.affectedRows,
    required this.insertId,
    required this.rows,
    this.metadata = const <String, dynamic>{},
  });

  @override
  final int affectedRows;

  @override
  final Object? insertId;

  @override
  final List<Map<String, dynamic>> rows;

  @override
  final Map<String, dynamic> metadata;

  @override
  bool get hasRows => rows.isNotEmpty;

  @override
  Map<String, dynamic>? get firstRow => hasRows ? rows.firstOrNull : null;
}
