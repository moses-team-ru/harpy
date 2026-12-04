import 'package:harpy/src/work/work_json.dart';
import 'package:harpy/src/work/work_store_values.dart';
import 'package:harpy/src/work/work_types.dart';
import 'package:postgres/postgres.dart' as pg;

/// An expiring PostgreSQL queue claim carrying its fencing generation.
final class PostgreSQLJobLease {
  const PostgreSQLJobLease._(
    this.job,
    this.expiresAt,
    this.payload,
    this.secretReferences,
    this._generation,
  );

  /// Identity and state of the claimed job.
  final DurableJobSnapshot job;

  /// The database-clock expiry for this claim.
  final DateTime expiresAt;

  /// The validated job input.
  final Map<String, Object?> payload;

  /// References for the worker's authorized secret resolver.
  final Map<String, String> secretReferences;

  final int _generation;
}

/// Transaction available to a local PostgreSQL effect and its durable outbox.
final class PostgreSQLWorkTransaction {
  PostgreSQLWorkTransaction._(this._queue, this.session);

  /// The open transaction. Keep database effects inside this session.
  final pg.TxSession session;

  final PostgreSQLDurableWorkQueue _queue;

  /// Enqueues an effect in the same transaction as the application's write.
  Future<DurableJobSnapshot> enqueue({
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    String? deduplicationKey,
    DateTime? availableAt,
    Map<String, String> secretReferences = const {},
  }) => _queue._enqueue(
    session,
    tenantId: tenantId,
    operation: operation,
    version: version,
    payload: payload,
    scope: '',
    key: deduplicationKey,
    availableAt: availableAt,
    secretReferences: secretReferences,
  );
}

/// Durable work shared by multiple PostgreSQL workers.
///
/// Use a dedicated application database and a connection pool with verified
/// TLS. The trusted startup role calls [initialize]. Workers use database time
/// for leasing and lock one ready job without waiting for a peer's job lock.
/// Approved action jobs use their own SQLite admission and worker APIs.
final class PostgreSQLDurableWorkQueue {
  /// Registers queue definitions against an application-owned pool.
  PostgreSQLDurableWorkQueue({
    required pg.Pool<void> pool,
    required Iterable<DurableJobDefinition> definitions,
    this.leaseDuration = const Duration(seconds: 30),
  }) : _pool = pool,
       _definitions = registerWorkDefinitions(definitions) {
    if (leaseDuration < const Duration(milliseconds: 1) ||
        leaseDuration > const Duration(days: 1)) {
      throw ArgumentError('Configure a valid durable work lease.');
    }
  }

  /// Duration of a lease measured by the database clock.
  final Duration leaseDuration;

  final pg.Pool<void> _pool;
  final Map<(String, int), DurableJobDefinition> _definitions;
  static const _clock =
      'CAST(FLOOR(EXTRACT(EPOCH FROM clock_timestamp()) * 1000) AS bigint)';

  /// Creates the queue and audit tables, serializing concurrent setup.
  Future<void> initialize() => _transaction((session) async {
    await session.execute('SELECT pg_advisory_xact_lock(1258540038)');
    await session.execute('''
      CREATE TABLE IF NOT EXISTS _harpy_jobs (
        id text PRIMARY KEY NOT NULL,
        tenant_id text NOT NULL,
        operation text NOT NULL,
        version integer NOT NULL,
        scope text NOT NULL,
        dedupe_key text,
        digest text NOT NULL,
        payload text,
        secret_refs text,
        effect text NOT NULL,
        state text NOT NULL DEFAULT 'queued',
        attempts integer NOT NULL DEFAULT 0,
        max_attempts integer NOT NULL,
        retry_delay bigint NOT NULL,
        max_retry_delay bigint NOT NULL,
        available_at bigint NOT NULL,
        updated_at bigint NOT NULL,
        generation bigint NOT NULL DEFAULT 0,
        lease_until bigint,
        dispatch_started boolean NOT NULL DEFAULT false,
        result text,
        reason text,
        UNIQUE (tenant_id, operation, scope, dedupe_key)
      )
      ''');
    await session.execute('''
      CREATE INDEX IF NOT EXISTS _harpy_jobs_ready
      ON _harpy_jobs(state, available_at, id)
      ''');
    await session.execute('''
      CREATE INDEX IF NOT EXISTS _harpy_jobs_expiring
      ON _harpy_jobs(lease_until) WHERE state = 'leased'
      ''');
    await session.execute('''
      CREATE TABLE IF NOT EXISTS _harpy_job_audit (
        sequence bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        job_id text NOT NULL REFERENCES _harpy_jobs(id),
        at bigint NOT NULL,
        transition text NOT NULL,
        actor text,
        reason text
      )
      ''');
  });

  /// Performs trusted local database work and enqueues in one transaction.
  Future<T> transaction<T>(
    Future<T> Function(PostgreSQLWorkTransaction transaction) work,
  ) => _transaction(
    (session) => work(PostgreSQLWorkTransaction._(this, session)),
  );

  /// Enqueues versioned work with tenant and operation scoped idempotency.
  Future<DurableJobSnapshot> enqueue({
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    String? deduplicationKey,
    DateTime? availableAt,
    Map<String, String> secretReferences = const {},
  }) => transaction(
    (transaction) => transaction.enqueue(
      tenantId: tenantId,
      operation: operation,
      version: version,
      payload: payload,
      deduplicationKey: deduplicationKey,
      availableAt: availableAt,
      secretReferences: secretReferences,
    ),
  );

  /// Enqueues one stable UTC occurrence of a schedule.
  Future<DurableJobSnapshot> enqueueOccurrence({
    required String tenantId,
    required String scheduleId,
    required DateTime occurrence,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    Map<String, String> secretReferences = const {},
  }) {
    checkWorkIdentifier(scheduleId);
    return _transaction(
      (session) => _enqueue(
        session,
        tenantId: tenantId,
        operation: operation,
        version: version,
        payload: payload,
        scope: 'schedule',
        key: workJsonDigest(
          encodeWorkJson({
            'schedule': scheduleId,
            'utc': occurrence.toUtc().toIso8601String(),
          }),
        ),
        availableAt: occurrence,
        secretReferences: secretReferences,
      ),
    );
  }

  /// Reads one job in an already authorized tenant scope.
  Future<DurableJobSnapshot?> read({
    required String tenantId,
    required String id,
  }) => _safe(() async {
    final row = (await _query(
      _pool,
      'SELECT * FROM _harpy_jobs WHERE tenant_id = @tenant:text AND id = @id:text',
      {'tenant': tenantId, 'id': id},
    )).firstOrNull;
    return row == null ? null : readWorkSnapshot(row);
  });

  /// Lists unresolved work in an already authorized tenant scope.
  Future<List<DurableJobSnapshot>> unresolved({
    required String tenantId,
    int limit = 100,
  }) => _safe(
    () async => (await _query(
      _pool,
      '''
    SELECT * FROM _harpy_jobs WHERE tenant_id = @tenant:text
      AND state IN ('dead', 'quarantined', 'uncertain')
    ORDER BY updated_at, id LIMIT @limit:int4
    ''',
      {'tenant': tenantId, 'limit': limit.clamp(1, 1000)},
    )).map(readWorkSnapshot).toList(growable: false),
  );

  /// Reads attributable recovery and reconciliation records for one job.
  Future<List<DurableWorkAudit>> audit({
    required String tenantId,
    required String id,
    int limit = 100,
  }) => _safe(
    () async => (await _query(
      _pool,
      '''
    SELECT a.at, a.transition, a.actor, a.reason
    FROM _harpy_job_audit AS a JOIN _harpy_jobs AS j ON a.job_id = j.id
    WHERE j.tenant_id = @tenant:text AND j.id = @id:text
    ORDER BY a.sequence DESC LIMIT @limit:int4
    ''',
      {'tenant': tenantId, 'id': id, 'limit': limit.clamp(1, 1000)},
    )).map(readWorkAudit).toList(growable: false),
  );

  /// Atomically claims one compatible job without waiting for locked peers.
  Future<PostgreSQLJobLease?> claim({String? operation, String? tenantId}) =>
      _transaction((session) async {
        await _recoverExpired(session);
        for (var scanned = 0; scanned < 100; scanned++) {
          final row = (await _query(
            session,
            '''
            SELECT * FROM _harpy_jobs WHERE state = 'queued'
              AND available_at <= $_clock
              AND (@operation:text IS NULL OR operation = @operation:text)
              AND (@tenant:text IS NULL OR tenant_id = @tenant:text)
            ORDER BY available_at, id LIMIT 1 FOR UPDATE SKIP LOCKED
            ''',
            {'operation': operation, 'tenant': tenantId},
          )).firstOrNull;
          if (row == null) return null;
          final id = row['id']! as String;
          if (!_compatible(row)) {
            await _transition(
              session,
              id,
              DurableJobState.quarantined,
              'unsupportedVersion',
            );
            continue;
          }
          return _lease(
            (await _query(
              session,
              '''
            UPDATE _harpy_jobs SET state = 'leased', attempts = attempts + 1,
              generation = generation + 1, lease_until = $_clock + @lease:int8,
              dispatch_started = false, updated_at = $_clock, reason = NULL
            WHERE id = @id:text RETURNING *
            ''',
              {'id': id, 'lease': leaseDuration.inMilliseconds},
            )).single,
          );
        }
        return null;
      });

  /// Extends a valid lease without changing its fencing generation.
  Future<PostgreSQLJobLease> renew(PostgreSQLJobLease lease) => _transaction(
    (session) async => _lease(
      (await _query(
            session,
            '''
      UPDATE _harpy_jobs SET lease_until = $_clock + @duration:int8,
        updated_at = $_clock WHERE $_currentLease RETURNING *
      ''',
            {..._leaseKey(lease), 'duration': leaseDuration.inMilliseconds},
          )).firstOrNull ??
          _leaseLost(),
    ),
  );

  /// Atomically commits a fenced local effect, outbox, and completion.
  Future<DurableJobSnapshot> completeLocal(
    PostgreSQLJobLease lease,
    Future<Map<String, Object?>?> Function(
      PostgreSQLWorkTransaction transaction,
    )
    apply,
  ) => _transaction((session) async {
    final job = await _lockLease(session, lease);
    if (job['effect'] != DurableEffect.local.name) {
      throw const DurableWorkException(
        DurableWorkErrorCode.unsupportedOperation,
      );
    }
    final result = await apply(PostgreSQLWorkTransaction._(this, session));
    final row = await _complete(
      session,
      _currentLease,
      _leaseKey(lease),
      result,
    );
    return readWorkSnapshot(row ?? _leaseLost());
  });

  /// Persists dispatch before a remote request and returns its stable key.
  Future<String> beginRemote(PostgreSQLJobLease lease) =>
      _transaction((session) async {
        final row = (await _query(session, '''
        UPDATE _harpy_jobs
        SET dispatch_started = true, updated_at = $_clock
        WHERE $_currentLease AND effect != 'local' AND NOT dispatch_started
        RETURNING id
        ''', _leaseKey(lease))).firstOrNull;
        return (row ?? _leaseLost())['id']! as String;
      });

  /// Records the confirmed outcome of an in-flight remote dispatch.
  Future<DurableJobSnapshot> completeRemote(
    PostgreSQLJobLease lease, {
    Map<String, Object?>? result,
  }) => _transaction(
    (session) async => readWorkSnapshot(
      await _complete(
            session,
            '$_currentLease AND dispatch_started',
            _leaseKey(lease),
            result,
          ) ??
          _leaseLost(),
    ),
  );

  /// Releases a failed attempt for retry, exhaustion, or reconciliation.
  Future<DurableJobSnapshot> fail(PostgreSQLJobLease lease) => _transaction(
    (session) async => readWorkSnapshot(
      await _failed(session, await _lockLease(session, lease)),
    ),
  );

  /// Audits and requeues authorized exhausted or compatible quarantined work.
  Future<DurableJobSnapshot> recover({
    required String tenantId,
    required String id,
    required DurableRecoveryDecision decision,
    required bool Function(DurableRecoveryDecision, DurableJobSnapshot)
    authorize,
  }) =>
      _operatorAction(tenantId, id, decision, authorize, (session, row) async {
        if ((row['state'] != DurableJobState.dead.name &&
                row['state'] != DurableJobState.quarantined.name) ||
            !_compatible(row)) {
          _recoveryDenied();
        }
        final reset = await _reset(session, id);
        await _writeAudit(session, id, 'requeued', decision: decision);
        return readWorkSnapshot(reset);
      });

  /// Audits a verified downstream outcome before completing or requeuing it.
  Future<DurableJobSnapshot> reconcile({
    required String tenantId,
    required String id,
    required DurableRecoveryDecision decision,
    required DurableReconciliation reconciliation,
    required bool Function(DurableRecoveryDecision, DurableJobSnapshot)
    authorize,
    Map<String, Object?>? result,
  }) =>
      _operatorAction(tenantId, id, decision, authorize, (session, row) async {
        if (row['state'] != DurableJobState.uncertain.name) _recoveryDenied();
        final settled = switch (reconciliation) {
          DurableReconciliation.applied => (await _complete(
            session,
            'id = @id:text',
            {'id': id},
            result,
          ))!,
          DurableReconciliation.absent => await _reset(session, id),
        };
        await _writeAudit(
          session,
          id,
          'reconciled.${reconciliation.name}',
          decision: decision,
        );
        return readWorkSnapshot(settled);
      });

  /// Prunes old results while keeping the original job's dedupe tombstone.
  Future<int> pruneResults({
    required String tenantId,
    required DateTime before,
  }) => _safe(
    () async => (await _query(
      _pool,
      '''
        UPDATE _harpy_jobs SET result = NULL WHERE tenant_id = @tenant:text
          AND state = 'succeeded' AND updated_at < @before:int8
          AND result IS NOT NULL
        ''',
      {'tenant': tenantId, 'before': before.millisecondsSinceEpoch},
    )).affectedRows,
  );

  Future<DurableJobSnapshot> _enqueue(
    pg.Session session, {
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    required String scope,
    required String? key,
    required DateTime? availableAt,
    required Map<String, String> secretReferences,
  }) async {
    checkWorkIdentifier(tenantId);
    if (key != null) checkWorkIdentifier(key);
    final definition = _definitions[(operation, version)];
    if (definition == null) {
      throw const DurableWorkException(
        DurableWorkErrorCode.unsupportedOperation,
      );
    }
    if (definition.requiresApproval) {
      throw const DurableWorkException(DurableWorkErrorCode.authorityDenied);
    }
    final validated = validateWorkInput(definition, payload, secretReferences);
    final digest = validated.digest;
    final id = newWorkId();
    final row = (await _query(
      session,
      '''
      INSERT INTO _harpy_jobs (
        id, tenant_id, operation, version, scope, dedupe_key, digest, payload,
        secret_refs, effect, max_attempts, retry_delay, max_retry_delay,
        available_at, updated_at
      ) VALUES (
        @id:text, @tenant:text, @operation:text, @version:int4, @scope:text,
        @key:text, @digest:text, @payload:text, @refs:text, @effect:text,
        @attempts:int4, @retry:int8, @maximum:int8,
        COALESCE(@available:int8, $_clock), $_clock
      ) ON CONFLICT(tenant_id, operation, scope, dedupe_key) DO NOTHING
      RETURNING *
      ''',
      {
        'id': id,
        'tenant': tenantId,
        'operation': operation,
        'version': version,
        'scope': scope,
        'key': key,
        'digest': digest,
        'payload': validated.content,
        'refs': validated.references,
        'effect': definition.effect.name,
        'attempts': definition.maxAttempts,
        'retry': definition.retryDelay.inMilliseconds,
        'maximum': definition.maxRetryDelay.inMilliseconds,
        'available': availableAt?.millisecondsSinceEpoch,
      },
    )).firstOrNull;
    if (row != null) return readWorkSnapshot(row);
    final existing = (await _query(
      session,
      '''
      SELECT * FROM _harpy_jobs WHERE tenant_id = @tenant:text
        AND operation = @operation:text AND scope = @scope:text
        AND dedupe_key = @key:text
      ''',
      {'tenant': tenantId, 'operation': operation, 'scope': scope, 'key': key},
    )).single;
    if (existing['digest'] != digest) {
      throw const DurableWorkException(
        DurableWorkErrorCode.idempotencyConflict,
      );
    }
    return readWorkSnapshot(existing);
  }

  Future<void> _recoverExpired(pg.Session session) async {
    final rows = await _query(session, '''
      SELECT * FROM _harpy_jobs WHERE state = 'leased' AND lease_until <= $_clock
      ORDER BY lease_until LIMIT 100 FOR UPDATE SKIP LOCKED
      ''');
    for (final row in rows) {
      await _failed(session, row, expired: true);
    }
  }

  Future<Map<String, Object?>> _failed(
    pg.Session session,
    Map<String, Object?> row, {
    bool expired = false,
  }) {
    final id = row['id']! as String;
    final failure = workFailure(
      row,
      dispatched: row['dispatch_started'] == true,
      expired: expired,
    );
    return _transition(
      session,
      id,
      failure.state,
      failure.reason,
      delay: failure.delay,
    );
  }

  Future<Map<String, Object?>> _transition(
    pg.Session session,
    String id,
    DurableJobState state,
    String reason, {
    int delay = 0,
  }) async {
    final row = (await _query(
      session,
      '''
      UPDATE _harpy_jobs SET state = @state:text, lease_until = NULL,
        reason = @reason:text, updated_at = $_clock,
        available_at = $_clock + @delay:int8 WHERE id = @id:text RETURNING *
      ''',
      {'id': id, 'state': state.name, 'reason': reason, 'delay': delay},
    )).single;
    if (state != DurableJobState.queued) {
      await _writeAudit(session, id, state.name);
    }
    return row;
  }

  Future<Map<String, Object?>?> _complete(
    pg.Session session,
    String filter,
    Map<String, Object?> parameters,
    Map<String, Object?>? result,
  ) async => (await _query(
    session,
    '''
    UPDATE _harpy_jobs SET state = 'succeeded', lease_until = NULL,
      payload = NULL, secret_refs = NULL, reason = NULL,
      result = @result:text, updated_at = $_clock
    WHERE $filter RETURNING *
    ''',
    {
      ...parameters,
      'result': result == null ? null : encodeDurableData(result),
    },
  )).firstOrNull;

  Future<Map<String, Object?>> _reset(pg.Session session, String id) async =>
      (await _query(
        session,
        '''
        UPDATE _harpy_jobs SET state = 'queued', attempts = 0, reason = NULL,
          available_at = $_clock, updated_at = $_clock, dispatch_started = false
        WHERE id = @id:text RETURNING *
        ''',
        {'id': id},
      )).single;

  Future<Map<String, Object?>> _lockLease(
    pg.Session session,
    PostgreSQLJobLease lease,
  ) async =>
      (await _query(
        session,
        'SELECT * FROM _harpy_jobs WHERE $_currentLease FOR UPDATE',
        _leaseKey(lease),
      )).firstOrNull ??
      _leaseLost();

  static const _currentLease =
      '''
  id = @id:text AND tenant_id = @tenant:text AND state = 'leased'
    AND generation = @generation:int8 AND lease_until > $_clock
  ''';

  Map<String, Object?> _leaseKey(PostgreSQLJobLease lease) => {
    'id': lease.job.id,
    'tenant': lease.job.tenantId,
    'generation': lease._generation,
  };

  Future<DurableJobSnapshot> _operatorAction(
    String tenantId,
    String id,
    DurableRecoveryDecision decision,
    bool Function(DurableRecoveryDecision, DurableJobSnapshot) authorize,
    Future<DurableJobSnapshot> Function(pg.Session, Map<String, Object?>)
    action,
  ) {
    checkWorkIdentifier(decision.actor);
    checkWorkIdentifier(decision.reason);
    return _transaction((session) async {
      final row = (await _query(
        session,
        '''
        SELECT * FROM _harpy_jobs WHERE tenant_id = @tenant:text
          AND id = @id:text FOR UPDATE
        ''',
        {'tenant': tenantId, 'id': id},
      )).firstOrNull;
      if (row == null || !authorize(decision, readWorkSnapshot(row))) {
        _recoveryDenied();
      }
      return action(session, row);
    });
  }

  Future<void> _writeAudit(
    pg.Session session,
    String id,
    String transition, {
    DurableRecoveryDecision? decision,
  }) async {
    await _query(
      session,
      '''
      INSERT INTO _harpy_job_audit(job_id, at, transition, actor, reason)
      VALUES (@id:text, $_clock, @transition:text, @actor:text, @reason:text)
      ''',
      {
        'id': id,
        'transition': transition,
        'actor': decision?.actor,
        'reason': decision?.reason,
      },
    );
  }

  bool _compatible(Map<String, Object?> row) {
    final definition =
        _definitions[(row['operation']! as String, row['version']! as int)];
    return definition != null &&
        !definition.requiresApproval &&
        definition.effect.name == row['effect'];
  }

  PostgreSQLJobLease _lease(Map<String, Object?> row) => PostgreSQLJobLease._(
    readWorkSnapshot(row),
    workInstant(row['lease_until']! as int),
    decodeWorkJson(row['payload']! as String),
    Map<String, String>.unmodifiable(
      decodeWorkJson(row['secret_refs']! as String).cast<String, String>(),
    ),
    row['generation']! as int,
  );

  static Never _leaseLost() =>
      throw const DurableWorkException(DurableWorkErrorCode.leaseLost);

  static Never _recoveryDenied() =>
      throw const DurableWorkException(DurableWorkErrorCode.recoveryDenied);

  Future<T> _transaction<T>(Future<T> Function(pg.TxSession) work) => _safe(
    () => _pool.runTx(
      work,
      settings: pg.TransactionSettings(
        isolationLevel: pg.IsolationLevel.readCommitted,
      ),
    ),
  );

  Future<T> _safe<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on pg.PgException {
      throw const DurableWorkException(DurableWorkErrorCode.storageUnavailable);
    }
  }

  Future<_PostgresRows> _query(
    pg.Session session,
    String sql, [
    Map<String, Object?>? parameters,
  ]) async => _PostgresRows(
    await session.execute(pg.Sql.named(sql), parameters: parameters),
  );
}

final class _PostgresRows extends Iterable<Map<String, Object?>> {
  const _PostgresRows(this._result);

  final pg.Result _result;

  @override
  Iterator<Map<String, Object?>> get iterator =>
      _result.map((row) => row.toColumnMap()).iterator;

  int get affectedRows => _result.affectedRows;
}
