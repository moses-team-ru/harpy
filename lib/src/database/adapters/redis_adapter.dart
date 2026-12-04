import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:harpy/src/database/database_connection.dart';
import 'package:redis/redis.dart' as redis;

/// Redis connection for command and reply operations using RESP2.
class RedisAdapter implements DatabaseConnection {
  RedisAdapter._(this.config, this._socket, this._command, this._timeout);

  /// Opens a Redis connection and verifies that it answers commands.
  static Future<RedisAdapter> create(Map<String, dynamic> config) async {
    final host = config['host'] as String? ?? 'localhost';
    final port = config['port'] as int? ?? 6379;
    final database = config['database'] as int? ?? 0;
    final username = config['username'] as String?;
    final password = config['password'] as String?;
    final connectTimeout = Duration(
      seconds: config['connectTimeout'] as int? ?? 30,
    );
    final queryTimeout = Duration(
      seconds: config['queryTimeout'] as int? ?? 30,
    );
    if (username != null && password == null) {
      throw const ConnectionException(
        'Redis requires a password with a username',
      );
    }
    if (database < 0 ||
        connectTimeout.inMicroseconds <= 0 ||
        queryTimeout.inMicroseconds <= 0) {
      throw const ConnectionException('Invalid Redis database or timeout');
    }
    Socket? socket;
    try {
      socket = (config['useSSL'] as bool? ?? false)
          ? await SecureSocket.connect(host, port, timeout: connectTimeout)
          : await Socket.connect(host, port, timeout: connectTimeout);
      final client = await redis.RedisConnection().connectWithSocket(socket);
      final adapter = RedisAdapter._(config, socket, client, queryTimeout);
      if (password != null) {
        await adapter._send(['AUTH', if (username != null) username, password]);
      }
      if (database != 0) await adapter._send(['SELECT', database.toString()]);
      if (!await adapter.ping()) {
        throw const ConnectionException('Redis did not answer PING');
      }
      return adapter;
    } on Object {
      socket?.destroy();
      throw const ConnectionException('Could not connect to Redis');
    }
  }

  @override
  final Map<String, dynamic> config;
  final Socket _socket;
  final redis.Command _command;
  final Duration _timeout;
  bool _connected = true;

  @override
  bool get isConnected => _connected;

  @override
  Future<void> connect() async {
    if (!_connected) {
      throw const ConnectionException(
        'Cannot reconnect closed Redis connection. Create a new instance.',
      );
    }
  }

  @override
  Future<void> disconnect() async {
    if (!_connected) return;
    _connected = false;
    _socket.destroy();
  }

  Future<Object?> _send(List<Object> command) async {
    if (!_connected) {
      throw const ConnectionException('Redis connection is closed');
    }
    try {
      return await _command.send_object(command).timeout(_timeout);
    } on redis.RedisError {
      final name = command.first;
      throw QueryException('Redis rejected $name');
    } on TimeoutException {
      await disconnect();
      throw const ConnectionException('Redis command timed out');
    } on Object {
      await disconnect();
      throw const ConnectionException('Redis connection failed');
    }
  }

  static const _streamCommands = {
    'CLIENT',
    'DISCARD',
    'EXEC',
    'HELLO',
    'MONITOR',
    'MULTI',
    'PSUBSCRIBE',
    'PSYNC',
    'PUNSUBSCRIBE',
    'QUIT',
    'RESET',
    'SHUTDOWN',
    'SSUBSCRIBE',
    'SUBSCRIBE',
    'SUNSUBSCRIBE',
    'SYNC',
    'UNSUBSCRIBE',
    'UNWATCH',
    'WATCH',
  };

  @override
  Future<DatabaseResult> execute(
    String query, [
    List<Object?>? parameters,
  ]) async {
    final trimmed = query.trim();
    final raw = trimmed.toUpperCase().startsWith('REDIS:')
        ? trimmed.substring(6).trim()
        : trimmed;
    if (raw.isEmpty) throw const QueryException('A Redis command is required');
    final tokens = raw.split(RegExp(r'\s+'));
    final command = tokens.first.toUpperCase();
    if (_streamCommands.contains(command)) {
      throw QueryException('$command needs a dedicated Redis client');
    }
    final reply = await _send([
      command,
      ...tokens.skip(1),
      for (final value in parameters ?? const <Object?>[]) _argument(value),
    ]);
    return RedisResult(
      affectedRows: 0,
      insertId: null,
      rows: [
        if (reply != null) {'value': reply},
      ],
    );
  }

  static Object _argument(Object? value) => switch (value) {
    String() => value,
    num() => value.toString(),
    Uint8List() => redis.RedisBulk(value),
    _ => throw const QueryException(
      'Redis parameters must be strings, numbers, or byte lists',
    ),
  };

  @override
  Future<DatabaseTransaction?> beginTransaction() async => null;

  @override
  Future<bool> ping() async {
    try {
      return await _send(['PING']) == 'PONG';
    } on DatabaseException {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> getDatabaseInfo() async {
    final info = await _send(['INFO', 'server']);
    final version = info is String
        ? RegExp(
            r'^redis_version:([^\r\n]+)',
            multiLine: true,
          ).firstMatch(info)?.group(1)
        : null;
    return {
      'type': 'redis',
      if (version != null) 'version': version,
      'host': config['host'] ?? 'localhost',
      'database': config['database'] ?? 0,
      'connected': isConnected,
    };
  }
}

/// Redis database result implementation.
class RedisResult implements DatabaseResult {
  /// Creates a Redis command result.
  const RedisResult({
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
  Map<String, dynamic>? get firstRow => rows.firstOrNull;
}
