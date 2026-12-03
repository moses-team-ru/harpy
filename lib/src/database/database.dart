import 'dart:async';

import 'package:harpy/src/database/adapters/mongodb_adapter.dart' as mongo;
import 'package:harpy/src/database/adapters/mysql_adapter.dart' as mysql;
import 'package:harpy/src/database/adapters/postgresql_adapter.dart'
    as postgres;
import 'package:harpy/src/database/adapters/redis_adapter.dart' as redis;
import 'package:harpy/src/database/adapters/sqlite_adapter.dart' as sqlite;
import 'package:harpy/src/database/database_connection.dart';
import 'package:talker/talker.dart';

/// Main database manager class
///
/// Provides high-level database operations and connection management
class Database {
  Database._({required this.connection, required this.config});

  /// Database connection instance
  final DatabaseConnection connection;

  /// Database configuration
  final Map<String, dynamic> config;

  /// Talker instance for logging
  final Talker _talker = Talker();

  /// Create database instance
  static Future<Database> connect(Map<String, dynamic> config) async {
    final adapter = _getAdapter(config['type'] as String);
    final connection = adapter.createConnection(config);
    await connection.connect();

    return Database._(connection: connection, config: config);
  }

  /// Execute raw query
  Future<DatabaseResult> query(String sql, [List<Object?>? parameters]) =>
      connection.execute(sql, parameters);

  /// Start a transaction
  Future<DatabaseTransaction?> beginTransaction() =>
      connection.beginTransaction();

  /// Execute multiple operations in a transaction
  Future<T> transaction<T>(
    Future<T> Function(DatabaseTransaction transaction) callback,
  ) async {
    DatabaseTransaction? transaction;
    try {
      transaction = await beginTransaction();
      if (transaction == null) {
        throw const DatabaseException('Database does not support transactions');
      }

      final result = await callback(transaction);
      await transaction.commit();
      return result;
    } on Exception catch (e) {
      _talker.error('Transaction failed: $e');
      await transaction?.rollback();
      rethrow;
    }
  }

  /// Close database connection
  Future<void> close() async {
    await connection.disconnect();
  }

  /// Check if database is connected
  bool get isConnected => connection.isConnected;

  /// Ping database
  Future<bool> ping() => connection.ping();

  /// Get database information
  Future<Map<String, dynamic>> getInfo() => connection.getDatabaseInfo();

  /// Get adapter for database type
  static DatabaseAdapter _getAdapter(String type) {
    switch (type.toLowerCase()) {
      case 'sqlite':
        return const SqliteDatabaseAdapter();
      case 'postgresql':
      case 'postgres':
        return const PostgreSQLAdapter();
      case 'mysql':
        return const MySQLAdapter();
      case 'mongodb':
      case 'mongo':
        return const MongoDBAdapter();
      case 'redis':
        return const RedisAdapter();
      default:
        throw ArgumentError('Unsupported database type: $type');
    }
  }
}

/// SQLite database adapter implementation
class SqliteDatabaseAdapter implements DatabaseAdapter {
  /// Singleton instance
  const SqliteDatabaseAdapter();

  @override
  DatabaseConnection createConnection(Map<String, dynamic> config) =>
      _DeferredConnection(config, sqlite.SqliteAdapter.create);

  @override
  String get type => 'sqlite';

  @override
  Set<DatabaseFeature> get supportedFeatures => {
        DatabaseFeature.transactions,
        DatabaseFeature.foreignKeys,
        DatabaseFeature.indexing,
        DatabaseFeature.fullTextSearch,
        DatabaseFeature.jsonSupport,
      };

  @override
  bool validateConfig(Map<String, dynamic> config) =>
      config.containsKey('path');
}

class _DeferredConnection implements DatabaseConnection {
  _DeferredConnection(this.config, this._create);

  @override
  final Map<String, dynamic> config;
  final Future<DatabaseConnection> Function(Map<String, dynamic>) _create;

  DatabaseConnection? _connection;
  Future<DatabaseConnection>? _opening;

  @override
  bool get isConnected => _connection?.isConnected ?? false;

  Future<DatabaseConnection> _resolve() async {
    if (_connection case final connection?) return connection;
    final opening = _opening ??= _create(config);
    try {
      return _connection = await opening;
    } finally {
      if (identical(_opening, opening)) _opening = null;
    }
  }

  @override
  Future<void> connect() async => (await _resolve()).connect();

  @override
  Future<void> disconnect() async {
    final connection = _connection ?? await _opening;
    await connection?.disconnect();
  }

  @override
  Future<DatabaseResult> execute(
    String query, [
    List<Object?>? parameters,
  ]) async =>
      (await _resolve()).execute(query, parameters);

  @override
  Future<DatabaseTransaction?> beginTransaction() async =>
      (await _resolve()).beginTransaction();

  @override
  Future<bool> ping() async => await _connection?.ping() ?? false;

  @override
  Future<Map<String, dynamic>> getDatabaseInfo() async =>
      (await _resolve()).getDatabaseInfo();
}

/// PostgreSQL database adapter factory.
class PostgreSQLAdapter implements DatabaseAdapter {
  /// Singleton instance
  const PostgreSQLAdapter();

  @override
  DatabaseConnection createConnection(Map<String, dynamic> config) =>
      _DeferredConnection(config, postgres.PostgreSQLAdapter.create);

  @override
  String get type => 'postgresql';

  @override
  Set<DatabaseFeature> get supportedFeatures => {
        DatabaseFeature.transactions,
        DatabaseFeature.foreignKeys,
        DatabaseFeature.indexing,
        DatabaseFeature.fullTextSearch,
        DatabaseFeature.jsonSupport,
        DatabaseFeature.geoSpatial,
        DatabaseFeature.replication,
      };

  @override
  bool validateConfig(Map<String, dynamic> config) =>
      config.containsKey('host') &&
      config.containsKey('database') &&
      config.containsKey('username');
}

/// MySQL database adapter factory.
class MySQLAdapter implements DatabaseAdapter {
  /// Singleton instance
  const MySQLAdapter();

  @override
  DatabaseConnection createConnection(Map<String, dynamic> config) =>
      _DeferredConnection(config, mysql.MySQLAdapter.create);

  @override
  String get type => 'mysql';

  @override
  Set<DatabaseFeature> get supportedFeatures => {
        DatabaseFeature.transactions,
        DatabaseFeature.foreignKeys,
        DatabaseFeature.indexing,
        DatabaseFeature.fullTextSearch,
        DatabaseFeature.jsonSupport,
        DatabaseFeature.replication,
      };

  @override
  bool validateConfig(Map<String, dynamic> config) =>
      config.containsKey('host') &&
      config.containsKey('database') &&
      config.containsKey('username');
}

/// MongoDB database adapter factory.
class MongoDBAdapter implements DatabaseAdapter {
  /// Singleton instance
  const MongoDBAdapter();

  @override
  DatabaseConnection createConnection(Map<String, dynamic> config) =>
      _DeferredConnection(config, mongo.MongoDBAdapter.create);

  @override
  String get type => 'mongodb';

  @override
  Set<DatabaseFeature> get supportedFeatures => {
        DatabaseFeature.indexing,
        DatabaseFeature.fullTextSearch,
        DatabaseFeature.jsonSupport,
        DatabaseFeature.geoSpatial,
        DatabaseFeature.aggregation,
        DatabaseFeature.replication,
        DatabaseFeature.sharding,
      };

  @override
  bool validateConfig(Map<String, dynamic> config) =>
      config.containsKey('uri') ||
      (config.containsKey('host') && config.containsKey('database'));
}

/// Redis database adapter factory.
class RedisAdapter implements DatabaseAdapter {
  /// Singleton instance
  const RedisAdapter();

  @override
  DatabaseConnection createConnection(Map<String, dynamic> config) =>
      _DeferredConnection(config, redis.RedisAdapter.create);

  @override
  String get type => 'redis';

  @override
  Set<DatabaseFeature> get supportedFeatures => {};

  @override
  bool validateConfig(Map<String, dynamic> config) =>
      config.containsKey('host');
}
