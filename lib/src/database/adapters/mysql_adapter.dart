import 'dart:async';

import 'package:collection/collection.dart';
import 'package:harpy/src/database/database_connection.dart';
import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart' as mysql;

/// MySQL database connection using the native MySQL protocol.
class MySQLAdapter implements DatabaseConnection {
  MySQLAdapter._(this.config, this._connection);

  /// Opens a MySQL connection using the supplied configuration.
  static Future<MySQLAdapter> create(Map<String, dynamic> config) async {
    try {
      final connection = await mysql.MySQLConnection.createConnection(
        host: config['host'] as String? ?? 'localhost',
        port: config['port'] as int? ?? 3306,
        userName: config['username'] as String,
        password: config['password'] as String? ?? '',
        databaseName: config['database'] as String?,
        secure: config['useSSL'] as bool? ?? true,
        onBadCertificate: (_) => false,
      );
      await connection.connect(
        timeoutMs: (config['timeout'] as int? ?? 30) * 1000,
      );
      return MySQLAdapter._(config, connection);
    } on Object {
      throw const ConnectionException('Could not connect to MySQL');
    }
  }

  @override
  final Map<String, dynamic> config;
  final mysql.MySQLConnection _connection;
  MySQLTransaction? _transaction;
  Future<void> _queued = Future.value();
  Future<void>? _closing;

  @override
  bool get isConnected => _closing == null && _connection.connected;

  @override
  Future<void> connect() async {
    if (!isConnected) {
      throw const ConnectionException(
        'Cannot reconnect closed MySQL connection. Create a new instance.',
      );
    }
  }

  @override
  Future<void> disconnect() => _closing ??= _close();

  Future<void> _close() async {
    await _queued;
    if (_connection.connected) await _connection.close();
  }

  @override
  Future<DatabaseResult> execute(String query, [List<Object?>? parameters]) {
    if (_transaction != null) {
      throw const TransactionException('Use the active MySQL transaction');
    }
    return _query(query, parameters);
  }

  Future<DatabaseResult> _query(String query, [List<Object?>? parameters]) {
    final queued = _queued.then((_) => _execute(query, parameters));
    _queued = queued.then<void>((_) {}, onError: (Object _) {});
    return queued;
  }

  Future<DatabaseResult> _execute(
    String query,
    List<Object?>? parameters,
  ) async {
    if (!isConnected) {
      throw const ConnectionException('Database connection is not active');
    }
    try {
      final mysql.IResultSet result;
      if (parameters == null || parameters.isEmpty) {
        result = await _connection.execute(query);
      } else {
        final statement = await _connection.prepare(query);
        try {
          result = await statement.execute(parameters);
        } finally {
          if (isConnected) await statement.deallocate();
        }
      }
      final id = result.lastInsertID;
      return MySQLResult(
        affectedRows: result.affectedRows.toInt(),
        insertId: id == BigInt.zero
            ? null
            : id.isValidInt
            ? id.toInt()
            : id,
        rows: [for (final row in result.rows) row.typedAssoc()],
      );
    } on MySQLServerException catch (error) {
      throw QueryException(
        'MySQL rejected the query',
        code: error.errorCode.toString(),
      );
    } on Object {
      throw const QueryException('MySQL query failed');
    }
  }

  @override
  Future<DatabaseTransaction?> beginTransaction() async {
    if (_transaction != null) {
      throw const TransactionException('A MySQL transaction is already active');
    }
    final transaction = MySQLTransaction._(this);
    _transaction = transaction;
    try {
      await _query('START TRANSACTION');
      return transaction;
    } on Object {
      _transaction = null;
      rethrow;
    }
  }

  @override
  Future<bool> ping() async {
    if (!isConnected || _transaction != null) return false;
    try {
      await execute('SELECT 1');
      return true;
    } on DatabaseException {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> getDatabaseInfo() async {
    final version = await execute('SELECT VERSION() AS version');
    final tables = await execute('SHOW TABLES');
    return {
      'type': 'mysql',
      'version': version.firstRow?['version'],
      'host': config['host'],
      'database': config['database'],
      'tables': [for (final row in tables.rows) row.values.firstOrNull],
      'connected': isConnected,
    };
  }
}

/// A transaction scoped to its owning MySQL connection.
class MySQLTransaction implements DatabaseTransaction {
  MySQLTransaction._(this._adapter);

  final MySQLAdapter _adapter;
  bool _ending = false;

  @override
  bool get isActive =>
      !_ending &&
      identical(_adapter._transaction, this) &&
      _adapter.isConnected;

  @override
  Future<void> commit() => _finish('COMMIT');

  @override
  Future<void> rollback() async {
    if (isActive) await _finish('ROLLBACK');
  }

  Future<void> _finish(String command) async {
    if (!isActive) {
      throw const TransactionException('Transaction is not active');
    }
    _ending = true;
    try {
      await _adapter._query(command);
    } on Object {
      await _adapter.disconnect();
      rethrow;
    } finally {
      _adapter._transaction = null;
    }
  }

  @override
  Future<DatabaseResult> execute(String query, [List<Object?>? parameters]) {
    if (!isActive) {
      throw const TransactionException('Transaction is not active');
    }
    return _adapter._query(query, parameters);
  }
}

/// MySQL database result implementation
class MySQLResult implements DatabaseResult {
  /// Create a new MySQL result
  const MySQLResult({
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
