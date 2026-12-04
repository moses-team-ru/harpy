import 'dart:async';
import 'dart:io';

import 'package:harpy/src/security/verified_principal.dart';
import 'package:harpy/src/work/work_json.dart';
import 'package:harpy/src/work/work_store_values.dart';
import 'package:harpy/src/work/work_types.dart';
import 'package:sqlite3/sqlite3.dart';

export 'package:harpy/src/work/work_types.dart';

part 'approved_actions.dart';

/// A fenced lease. Its payload belongs to the trusted worker that claimed it.
final class DurableJobLease {
  const DurableJobLease._(
    this.job,
    this._scope,
    this._generation,
    this.expiresAt,
    this.payload,
    this.secretReferences,
  );

  /// The job and its current attempt.
  final DurableJobSnapshot job;

  /// The end of the period during which this worker owns the job.
  final DateTime expiresAt;

  /// The validated job data.
  final Map<String, Object?> payload;

  /// References resolved at execution by application-owned secret policy.
  final Map<String, String> secretReferences;

  final String _scope;
  final int _generation;
}

/// Local transaction available to an application effect and its outbox.
final class DurableWorkTransaction {
  DurableWorkTransaction._(this._queue, this.database);

  /// The SQLite connection on which the local effect must commit.
  ///
  /// The callback must not commit, roll back, close, or use this handle after
  /// returning. All work in the callback must be synchronous.
  final Database database;

  final DurableWorkQueue _queue;

  /// Records a job, including a remote outbox effect, in this transaction.
  DurableJobSnapshot enqueue({
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    String? deduplicationKey,
    DateTime? availableAt,
    Map<String, String> secretReferences = const {},
  }) => _queue._enqueue(
    database,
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

/// A local SQLite job queue with durable deduplication and fenced leases.
///
/// Use a private directory on local disk shared by the application processes.
/// Restrict the database and its backups to the service account and authorized
/// operators. Callbacks that receive a transaction must perform their database
/// changes synchronously.
final class DurableWorkQueue {
  /// Registers trusted operation versions against a durable SQLite file.
  DurableWorkQueue({
    required String databasePath,
    required Iterable<DurableJobDefinition> definitions,
    DateTime Function()? clock,
    this.leaseDuration = const Duration(seconds: 30),
  }) : databasePath = File(databasePath).absolute.path,
       _clock = clock ?? DateTime.now,
       _definitions = registerWorkDefinitions(definitions) {
    if (databasePath.isEmpty ||
        databasePath == ':memory:' ||
        leaseDuration < const Duration(milliseconds: 1) ||
        leaseDuration > const Duration(days: 1)) {
      throw ArgumentError('Configure a durable SQLite file and a valid lease.');
    }
  }

  /// The SQLite file used for the queue and supported local effects.
  final String databasePath;

  /// Duration of each fenced ownership period.
  final Duration leaseDuration;

  final DateTime Function() _clock;
  final Map<(String, int), DurableJobDefinition> _definitions;

  int get _now => _clock().millisecondsSinceEpoch;

  /// Creates the durable queue and operator audit tables.
  void initialize() => _transaction((db) {
    db
      ..execute('''
      CREATE TABLE IF NOT EXISTS _harpy_jobs (
        id TEXT PRIMARY KEY NOT NULL,
        tenant_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        version INTEGER NOT NULL,
        scope TEXT NOT NULL,
        dedupe_key TEXT,
        digest TEXT NOT NULL,
        payload TEXT,
        secret_refs TEXT,
        effect TEXT NOT NULL,
        state TEXT NOT NULL DEFAULT 'queued',
        attempts INTEGER NOT NULL DEFAULT 0,
        max_attempts INTEGER NOT NULL,
        retry_delay INTEGER NOT NULL,
        max_retry_delay INTEGER NOT NULL,
        available_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        generation INTEGER NOT NULL DEFAULT 0,
        lease_until INTEGER,
        dispatch_started INTEGER NOT NULL DEFAULT 0,
        result TEXT,
        reason TEXT,
        UNIQUE (tenant_id, operation, scope, dedupe_key)
      )
      ''')
      ..execute('''
      CREATE INDEX IF NOT EXISTS _harpy_jobs_ready
      ON _harpy_jobs(state, available_at, id)
      ''')
      ..execute('''
      CREATE INDEX IF NOT EXISTS _harpy_jobs_expiring
      ON _harpy_jobs(lease_until) WHERE state = 'leased'
      ''')
      ..execute('''
      CREATE TABLE IF NOT EXISTS _harpy_job_audit (
        sequence INTEGER PRIMARY KEY,
        job_id TEXT NOT NULL REFERENCES _harpy_jobs(id),
        at INTEGER NOT NULL,
        transition TEXT NOT NULL,
        actor TEXT,
        reason TEXT
      )
      ''')
      ..execute('''
      CREATE TABLE IF NOT EXISTS _harpy_action_grants (
        approval_id TEXT PRIMARY KEY NOT NULL,
        job_id TEXT NOT NULL REFERENCES _harpy_jobs(id)
      )
      ''');
  });

  /// Performs trusted local work and outbox inserts in one transaction.
  T transaction<T>(T Function(DurableWorkTransaction transaction) apply) =>
      _transaction((db) => apply(DurableWorkTransaction._(this, db)));

  /// Enqueues a job. Operation-scoped keys deduplicate across its versions.
  DurableJobSnapshot enqueue({
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    String? deduplicationKey,
    DateTime? availableAt,
    Map<String, String> secretReferences = const {},
  }) => _transaction(
    (db) => _enqueue(
      db,
      tenantId: tenantId,
      operation: operation,
      version: version,
      payload: payload,
      scope: '',
      key: deduplicationKey,
      availableAt: availableAt,
      secretReferences: secretReferences,
    ),
  );

  /// Enqueues a scheduled occurrence using its stable schedule ID and UTC time.
  DurableJobSnapshot enqueueOccurrence({
    required String tenantId,
    required String scheduleId,
    required DateTime occurrence,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    Map<String, String> secretReferences = const {},
  }) {
    checkWorkIdentifier(scheduleId);
    final key = encodeWorkJson({
      'schedule': scheduleId,
      'utc': occurrence.toUtc().toIso8601String(),
    });
    return _transaction(
      (db) => _enqueue(
        db,
        tenantId: tenantId,
        operation: operation,
        version: version,
        payload: payload,
        scope: 'schedule',
        key: workJsonDigest(key),
        availableAt: occurrence,
        secretReferences: secretReferences,
      ),
    );
  }

  /// Reads a job for a known tenant. Expose through an authorized endpoint.
  DurableJobSnapshot? read({required String tenantId, required String id}) =>
      _withDatabase((db) {
        final row = db.select(
          'SELECT * FROM _harpy_jobs WHERE tenant_id = ? AND id = ?',
          [tenantId, id],
        ).firstOrNull;
        return row == null ? null : readWorkSnapshot(row);
      });

  /// Lists unresolved work without returning job inputs or secret references.
  List<DurableJobSnapshot> unresolved({
    required String tenantId,
    int limit = 100,
  }) => _withDatabase(
    (db) => db
        .select(
          '''
          SELECT * FROM _harpy_jobs WHERE tenant_id = ?
            AND state IN ('dead', 'quarantined', 'uncertain')
          ORDER BY updated_at, id LIMIT ?
          ''',
          [tenantId, limit.clamp(1, 1000)],
        )
        .map(readWorkSnapshot)
        .toList(growable: false),
  );

  /// Reads attributable decisions for one job in a verified tenant scope.
  List<DurableWorkAudit> audit({
    required String tenantId,
    required String id,
    int limit = 100,
  }) => _withDatabase(
    (db) => db
        .select(
          '''
      SELECT a.at, a.transition, a.actor, a.reason
      FROM _harpy_job_audit AS a JOIN _harpy_jobs AS j ON a.job_id = j.id
      WHERE j.tenant_id = ? AND j.id = ?
      ORDER BY a.sequence DESC LIMIT ?
      ''',
          [tenantId, id, limit.clamp(1, 1000)],
        )
        .map(readWorkAudit)
        .toList(growable: false),
  );

  /// Claims the next available job in the application's worker pool.
  ///
  /// Set [operation] to limit the claim to a specialized worker. Use
  /// [ApprovedActionExecutor.claim] for approved actions.
  DurableJobLease? claim({String? operation, String? tenantId}) =>
      _claim(operation: operation, tenantId: tenantId, approved: false);

  DurableJobLease? _claim({
    required bool approved,
    String? operation,
    String? tenantId,
  }) => _transaction((db) {
    final now = _now;
    _recoverExpired(db, now);
    final operationFilter = operation == null ? '' : 'AND operation = ?';
    final tenantFilter = tenantId == null ? '' : 'AND tenant_id = ?';
    final scopeFilter = approved
        ? "LIKE 'approval:%'"
        : "NOT LIKE 'approval:%'";
    for (var scanned = 0; scanned < 100; scanned++) {
      final row = db
          .select(
            '''
        SELECT * FROM _harpy_jobs
        WHERE state = 'queued' AND available_at <= ?
          AND scope $scopeFilter $operationFilter $tenantFilter
        ORDER BY available_at, id LIMIT 1
        ''',
            [now, ?operation, ?tenantId],
          )
          .firstOrNull;
      if (row == null) return null;
      final id = row['id']! as String;
      if (!_compatible(row)) {
        _transition(
          db,
          id,
          DurableJobState.quarantined,
          now,
          reason: 'unsupportedVersion',
        );
        continue;
      }
      db.execute(
        '''
        UPDATE _harpy_jobs SET state = 'leased', attempts = attempts + 1,
          generation = generation + 1, lease_until = ?, dispatch_started = 0,
          updated_at = ?, reason = NULL WHERE id = ?
        ''',
        [now + leaseDuration.inMilliseconds, now, id],
      );
      return _lease(_byId(db, id));
    }
    return null;
  });

  /// Extends an active lease and returns its new expiry.
  DurableJobLease renew(DurableJobLease lease) => _transaction((db) {
    final now = _now;
    _requireLease(db, lease, now);
    db.execute(
      'UPDATE _harpy_jobs SET lease_until = ?, updated_at = ? WHERE id = ?',
      [now + leaseDuration.inMilliseconds, now, lease.job.id],
    );
    return _lease(_byId(db, lease.job.id));
  });

  /// Commits a local effect, any outbox enqueues, and job completion together.
  DurableJobSnapshot completeLocal(
    DurableJobLease lease,
    Map<String, Object?>? Function(DurableWorkTransaction transaction) apply,
  ) => _completeLocal(lease, apply, approved: false);

  DurableJobSnapshot _completeLocal(
    DurableJobLease lease,
    Map<String, Object?>? Function(DurableWorkTransaction transaction) apply, {
    required bool approved,
  }) => _transaction((db) {
    _checkAuthority(lease, approved);
    final row = _requireLease(db, lease, _now);
    _requireEffect(row, DurableEffect.local);
    final result = apply(DurableWorkTransaction._(this, db));
    final now = _now;
    _requireLease(db, lease, now);
    return _success(db, lease.job.id, now, result);
  });

  /// Marks an outbound attempt before the caller makes any remote request.
  ///
  /// Pass the returned value as the downstream idempotency key whenever the
  /// definition declares an idempotent remote effect.
  String beginRemote(DurableJobLease lease) =>
      _beginRemote(lease, approved: false);

  String _beginRemote(
    DurableJobLease lease, {
    required bool approved,
    void Function()? authorizeDispatch,
  }) => _transaction((db) {
    _checkAuthority(lease, approved);
    authorizeDispatch?.call();
    final now = _now;
    final row = _requireLease(db, lease, now);
    if (row['effect'] == DurableEffect.local.name ||
        row['dispatch_started'] != 0) {
      throw const DurableWorkException(DurableWorkErrorCode.leaseLost);
    }
    db.execute(
      'UPDATE _harpy_jobs SET dispatch_started = 1, updated_at = ? WHERE id = ?',
      [now, lease.job.id],
    );
    return lease.job.id;
  });

  /// Records the confirmed result of a started remote effect.
  DurableJobSnapshot completeRemote(
    DurableJobLease lease, {
    Map<String, Object?>? result,
  }) => _transaction((db) {
    final now = _now;
    final row = _requireLease(db, lease, now);
    if (row['dispatch_started'] != 1) {
      throw const DurableWorkException(DurableWorkErrorCode.leaseLost);
    }
    return _success(db, lease.job.id, now, result);
  });

  /// Releases a failed attempt for retry, exhaustion, or reconciliation.
  ///
  /// A non-idempotent remote attempt is uncertain once dispatch has started.
  DurableJobSnapshot fail(DurableJobLease lease) => _transaction((db) {
    final now = _now;
    final row = _requireLease(db, lease, now);
    _failed(db, row, now, expired: false);
    return readWorkSnapshot(_byId(db, lease.job.id));
  });

  /// Audits and requeues an exhausted or compatible quarantined job.
  ///
  /// The callback must check current operator policy for the authenticated
  /// actor and tenant. An uncertain job requires explicit reconciliation.
  DurableJobSnapshot recover({
    required String tenantId,
    required String id,
    required DurableRecoveryDecision decision,
    required bool Function(DurableRecoveryDecision, DurableJobSnapshot)
    authorize,
  }) => _operatorAction(tenantId, id, decision, authorize, (db, row, now) {
    if ((row['state'] != DurableJobState.dead.name &&
            row['state'] != DurableJobState.quarantined.name) ||
        !_compatible(row)) {
      throw const DurableWorkException(DurableWorkErrorCode.recoveryDenied);
    }
    _reset(db, id, now);
    _audit(db, id, now, 'requeued', decision: decision);
    return readWorkSnapshot(_byId(db, id));
  });

  /// Audits verified downstream reconciliation of an uncertain job.
  DurableJobSnapshot reconcile({
    required String tenantId,
    required String id,
    required DurableRecoveryDecision decision,
    required DurableReconciliation reconciliation,
    required bool Function(DurableRecoveryDecision, DurableJobSnapshot)
    authorize,
    Map<String, Object?>? result,
  }) => _operatorAction(tenantId, id, decision, authorize, (db, row, now) {
    if (row['state'] != DurableJobState.uncertain.name) {
      throw const DurableWorkException(DurableWorkErrorCode.recoveryDenied);
    }
    switch (reconciliation) {
      case DurableReconciliation.applied:
        _success(db, id, now, result);
      case DurableReconciliation.absent:
        _reset(db, id, now);
    }
    _audit(
      db,
      id,
      now,
      'reconciled.${reconciliation.name}',
      decision: decision,
    );
    return readWorkSnapshot(_byId(db, id));
  });

  /// Removes old completed results while retaining scoped dedupe tombstones.
  int pruneResults({required String tenantId, required DateTime before}) =>
      _transaction((db) {
        db.execute(
          '''
          UPDATE _harpy_jobs SET result = NULL
          WHERE tenant_id = ? AND state = 'succeeded' AND updated_at < ?
            AND result IS NOT NULL
          ''',
          [tenantId, before.millisecondsSinceEpoch],
        );
        return db.updatedRows;
      });

  DurableJobSnapshot _enqueue(
    Database db, {
    required String tenantId,
    required String operation,
    required int version,
    required Map<String, Object?> payload,
    required String scope,
    required String? key,
    required DateTime? availableAt,
    required Map<String, String> secretReferences,
    String? identity,
  }) {
    checkWorkIdentifier(tenantId);
    if (key != null) checkWorkIdentifier(key);
    final definition = _definitions[(operation, version)];
    if (definition == null) {
      throw const DurableWorkException(
        DurableWorkErrorCode.unsupportedOperation,
      );
    }
    if (definition.requiresApproval != scope.startsWith('approval:')) {
      throw const DurableWorkException(DurableWorkErrorCode.authorityDenied);
    }
    final validated = validateWorkInput(definition, payload, secretReferences);
    final digest = identity ?? validated.digest;
    if (key != null) {
      final prior = _findDeduped(db, tenantId, operation, scope, key, digest);
      if (prior != null) return prior;
    }
    final now = _now;
    final id = newWorkId();
    db.execute(
      '''
      INSERT INTO _harpy_jobs (
        id, tenant_id, operation, version, scope, dedupe_key, digest,
        payload, secret_refs, effect, max_attempts, retry_delay, max_retry_delay,
        available_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        id,
        tenantId,
        operation,
        version,
        scope,
        key,
        digest,
        validated.content,
        validated.references,
        definition.effect.name,
        definition.maxAttempts,
        definition.retryDelay.inMilliseconds,
        definition.maxRetryDelay.inMilliseconds,
        availableAt?.millisecondsSinceEpoch ?? now,
        now,
      ],
    );
    return readWorkSnapshot(_byId(db, id));
  }

  DurableJobSnapshot? _findDeduped(
    Database db,
    String tenantId,
    String operation,
    String scope,
    String key,
    String digest,
  ) {
    final existing = _dedupedRow(db, tenantId, operation, scope, key);
    if (existing == null) return null;
    if (existing['digest'] != digest) {
      throw const DurableWorkException(
        DurableWorkErrorCode.idempotencyConflict,
      );
    }
    return readWorkSnapshot(existing);
  }

  Row? _dedupedRow(
    Database db,
    String tenantId,
    String operation,
    String scope,
    String key,
  ) => db
      .select(
        '''
    SELECT * FROM _harpy_jobs
    WHERE tenant_id = ? AND operation = ? AND scope = ? AND dedupe_key = ?
    ''',
        [tenantId, operation, scope, key],
      )
      .firstOrNull;

  bool _compatible(Row row) {
    final definition =
        _definitions[(row['operation']! as String, row['version']! as int)];
    return definition != null &&
        definition.effect.name == row['effect'] &&
        definition.requiresApproval ==
            (row['scope']! as String).startsWith('approval:');
  }

  void _recoverExpired(Database db, int now) {
    final expired = db.select(
      '''
      SELECT * FROM _harpy_jobs WHERE state = 'leased' AND lease_until <= ?
      ORDER BY lease_until LIMIT 100
      ''',
      [now],
    );
    for (final row in expired) {
      _failed(db, row, now, expired: true);
    }
  }

  void _failed(Database db, Row row, int now, {required bool expired}) {
    final id = row['id']! as String;
    final failure = workFailure(
      row,
      dispatched: row['dispatch_started'] == 1,
      expired: expired,
    );
    _transition(
      db,
      id,
      failure.state,
      now,
      reason: failure.reason,
      availableAt: now + failure.delay,
    );
  }

  Row _requireLease(Database db, DurableJobLease lease, int now) {
    final row = db
        .select(
          '''
      SELECT * FROM _harpy_jobs WHERE id = ? AND tenant_id = ? AND state = 'leased'
        AND generation = ? AND lease_until > ?
      ''',
          [lease.job.id, lease.job.tenantId, lease._generation, now],
        )
        .firstOrNull;
    if (row == null) {
      throw const DurableWorkException(DurableWorkErrorCode.leaseLost);
    }
    return row;
  }

  void _checkAuthority(DurableJobLease lease, bool approved) {
    if (lease._scope.startsWith('approval:') != approved) {
      throw const DurableWorkException(DurableWorkErrorCode.authorityDenied);
    }
  }

  void _requireEffect(Row row, DurableEffect effect) {
    if (row['effect'] != effect.name) {
      throw const DurableWorkException(
        DurableWorkErrorCode.unsupportedOperation,
      );
    }
  }

  DurableJobSnapshot _success(
    Database db,
    String id,
    int now,
    Map<String, Object?>? result,
  ) {
    db.execute(
      '''
      UPDATE _harpy_jobs SET state = 'succeeded', lease_until = NULL,
        payload = NULL, secret_refs = NULL, reason = NULL, result = ?,
        updated_at = ? WHERE id = ?
      ''',
      [if (result == null) null else encodeDurableData(result), now, id],
    );
    return readWorkSnapshot(_byId(db, id));
  }

  void _transition(
    Database db,
    String id,
    DurableJobState state,
    int now, {
    required String reason,
    int? availableAt,
  }) {
    db.execute(
      '''
      UPDATE _harpy_jobs SET state = ?, lease_until = NULL, reason = ?,
        updated_at = ?, available_at = ? WHERE id = ?
      ''',
      [state.name, reason, now, availableAt ?? now, id],
    );
    if (state != DurableJobState.queued) _audit(db, id, now, state.name);
  }

  void _reset(Database db, String id, int now) {
    db.execute(
      '''
      UPDATE _harpy_jobs SET state = 'queued', attempts = 0, reason = NULL,
        available_at = ?, updated_at = ?, dispatch_started = 0 WHERE id = ?
      ''',
      [now, now, id],
    );
  }

  DurableJobSnapshot _operatorAction(
    String tenantId,
    String id,
    DurableRecoveryDecision decision,
    bool Function(DurableRecoveryDecision, DurableJobSnapshot) authorize,
    DurableJobSnapshot Function(Database, Row, int) effect,
  ) {
    checkWorkIdentifier(decision.actor);
    checkWorkIdentifier(decision.reason);
    return _transaction((db) {
      final row = db.select(
        'SELECT * FROM _harpy_jobs WHERE tenant_id = ? AND id = ?',
        [tenantId, id],
      ).firstOrNull;
      if (row == null || !authorize(decision, readWorkSnapshot(row))) {
        throw const DurableWorkException(DurableWorkErrorCode.recoveryDenied);
      }
      return effect(db, row, _now);
    });
  }

  void _audit(
    Database db,
    String id,
    int now,
    String transition, {
    DurableRecoveryDecision? decision,
  }) {
    db.execute(
      '''
      INSERT INTO _harpy_job_audit (job_id, at, transition, actor, reason)
      VALUES (?, ?, ?, ?, ?)
      ''',
      [id, now, transition, decision?.actor, decision?.reason],
    );
  }

  Row _byId(Database db, String id) =>
      db.select('SELECT * FROM _harpy_jobs WHERE id = ?', [id]).single;

  DurableJobLease _lease(Row row) => DurableJobLease._(
    readWorkSnapshot(row),
    row['scope']! as String,
    row['generation']! as int,
    workInstant(row['lease_until']! as int),
    decodeWorkJson(row['payload']! as String),
    Map<String, String>.unmodifiable(
      decodeWorkJson(row['secret_refs']! as String).cast<String, String>(),
    ),
  );

  T _transaction<T>(T Function(Database) work) => _withDatabase((db) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = requireSynchronousWork(work(db));
      db.execute('COMMIT');
      return result;
    } on Object {
      db.execute('ROLLBACK');
      rethrow;
    }
  });

  T _withDatabase<T>(T Function(Database) work) {
    try {
      final db = sqlite3.open(databasePath);
      try {
        db
          ..execute('PRAGMA busy_timeout = 5000')
          ..execute('PRAGMA foreign_keys = ON')
          ..execute('PRAGMA synchronous = FULL');
        return work(db);
      } finally {
        db.close();
      }
    } on SqliteException {
      throw const DurableWorkException(DurableWorkErrorCode.storageUnavailable);
    }
  }
}
