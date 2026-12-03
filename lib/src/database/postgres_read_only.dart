import 'package:postgres/postgres.dart' as pg;

/// Runs a read-only PostgreSQL operation with the inspector's TLS policy.
Future<T> withReadOnlyPostgres<T>(
  String raw,
  Future<T> Function(pg.TxSession) action, {
  pg.IsolationLevel isolationLevel = pg.IsolationLevel.readCommitted,
}) async {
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
    return await connection.runTx(
      action,
      settings: pg.TransactionSettings(
        accessMode: pg.AccessMode.readOnly,
        isolationLevel: isolationLevel,
      ),
    );
  } finally {
    await connection.close();
  }
}
