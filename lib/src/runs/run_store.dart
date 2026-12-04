import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:harpy/src/runs/frozen_run_plan.dart';
import 'package:harpy/src/runs/runner_qualification.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Final state of an execution attempt, independent of verification.
enum RunOutcome {
  /// The worker completed normally.
  completed,

  /// Runner or policy qualification failed.
  preparationFailed,

  /// Owned work stopped following a cancellation request.
  cancelled,

  /// A budget prevented progress.
  budgetExhausted,

  /// The controller lost contact or could not confirm cleanup.
  interrupted,

  /// The worker reported an execution error.
  failed,
}

/// Trusted verifier's observation of one frozen check.
enum CheckOutcome {
  /// The acceptance condition passed.
  passed,

  /// The acceptance condition failed.
  failed,

  /// The trusted check did not finish within its deadline.
  timedOut,

  /// Trusted setup or infrastructure was unavailable.
  setupFailed,
}

/// Persisted independent verdict for the exact candidate.
enum RunVerdict {
  /// Every required check passed.
  verified,

  /// A required check failed.
  failed,

  /// A required check was missing or unable to finish.
  incomplete,

  /// A required check produced conflicting observations.
  flaky,
}

/// Provenance of usage accounting.
enum RunUsageStatus {
  /// Billed values confirmed by a trusted accounting source.
  confirmed,

  /// A non-authoritative provider estimate.
  estimated,

  /// The provider could not report usage.
  unavailable,
}

/// Stored run format unsupported by the current reader.
final class UnsupportedRunFormat implements Exception {
  /// Creates a stable diagnostic for [format].
  const UnsupportedRunFormat(this.format);

  /// Independent format that the reader cannot interpret.
  final String format;
}

/// Trusted limits for a group and its individual attempts.
class RunLimits {
  /// Sets strict bounds on the permitted reservations and leases.
  RunLimits({
    required this.time,
    required this.attemptTime,
    required this.maxConcurrent,
    required this.tokens,
    required this.attemptTokens,
    required this.costMicros,
    required this.attemptCostMicros,
    required this.currency,
    required this.pricing,
  }) {
    if (time <= Duration.zero ||
        time > const Duration(days: 7) ||
        attemptTime < const Duration(milliseconds: 1) ||
        attemptTime > time ||
        maxConcurrent < 1 ||
        maxConcurrent > 128 ||
        !_validAmounts(tokens, costMicros) ||
        !_validAmounts(attemptTokens, attemptCostMicros) ||
        attemptTokens > tokens ||
        attemptCostMicros > costMicros ||
        !_currency.hasMatch(currency) ||
        !isRunIdentifier(pricing)) {
      throw ArgumentError('Invalid run limits');
    }
  }

  /// Group wall-clock allowance.
  final Duration time;

  /// Individual attempt wall-clock allowance.
  final Duration attemptTime;

  /// Number of simultaneous owned attempts.
  final int maxConcurrent;

  /// Maximum group tokens across admitted requests.
  final int tokens;

  /// Maximum tokens across requests for one attempt.
  final int attemptTokens;

  /// Group spend ceiling in millionths of [currency].
  final int costMicros;

  /// Spend ceiling for one attempt, in millionths of [currency].
  final int attemptCostMicros;

  /// Three-letter ISO-style currency code.
  final String currency;

  /// Identifier for the trusted pricing table.
  final String pricing;
}

final _currency = RegExp(r'^[A-Z]{3}$');

bool _validAmounts(int tokens, int costMicros) =>
    tokens >= 0 &&
    tokens <= 1000000000000 &&
    costMicros >= 0 &&
    costMicros <= 1000000000000;

/// Ownership fence issued only to the controller that claimed the attempt.
class RunLease {
  RunLease._(this.run, this._fence);

  /// Attempt identifier.
  final String run;
  final String _fence;
}

/// Local run-state storage shared by command-line and terminal clients.
///
/// This class enforces durable state transitions. A qualified runner must
/// enforce execution limits against the actual guest or worker.
class RunStore {
  /// Opens the local SQLite index. Close it with [close].
  RunStore({String? databasePath, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      _db = _open(databasePath);

  final DateTime Function() _clock;
  final sqlite.Database _db;
  static final _random = Random.secure();

  /// Maximum trusted redacted bytes in one evidence artifact.
  static const maxArtifactBytes = 1024 * 1024;
  static const _maxEvidenceBytes = 8 * maxArtifactBytes;
  static const _maxObservations = 256;

  /// Default availability window for unpinned evidence.
  static const evidenceRetention = Duration(days: 30);

  static sqlite.Database _open(String? databasePath) {
    final file = File(
      databasePath ??
          path.join(workspaceStateDirectory(), 'runs', 'index.sqlite'),
    );
    final folder = file.parent..createSync(recursive: true);
    if (databasePath == null) {
      if (FileSystemEntity.typeSync(folder.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          FileSystemEntity.typeSync(file.path, followLinks: false) ==
              FileSystemEntityType.link) {
        throw FileSystemException(
          'Refusing a symlinked run-state index',
          file.path,
        );
      }
      if (!Platform.isWindows &&
          folder.statSync().mode & 0x3f != 0 &&
          Process.runSync('/bin/chmod', ['700', folder.path]).exitCode != 0) {
        throw FileSystemException(
          'Unable to secure run-state directory',
          folder.path,
        );
      }
    }
    final db = sqlite.sqlite3.open(file.path);
    try {
      db
        ..execute('PRAGMA busy_timeout = 5000')
        ..execute('PRAGMA foreign_keys = ON')
        ..execute('BEGIN IMMEDIATE');
      final version = db.select('PRAGMA user_version').single['user_version'];
      if (version == 0) {
        db
          ..execute(_schema)
          ..execute('PRAGMA user_version = 2');
      } else if (version == 1) {
        db
          ..execute(_addFormatVersions)
          ..execute('PRAGMA user_version = 2');
      } else if (version != 2) {
        throw FileSystemException('Unsupported run-state schema', file.path);
      }
      db.execute('COMMIT');
      return db;
    } on Object {
      db.close();
      rethrow;
    }
  }

  /// Closes the connection after use.
  void close() => _db.close();

  /// Creates an execution group with a common frozen acceptance contract.
  String createGroup({
    required String root,
    required FrozenRunPlan plan,
    required RunLimits limits,
  }) {
    final id = _id();
    _db.execute(
      '''
      INSERT INTO run_groups (
        id, root, revision, plan_digest, manifest_version, plan_version, required_checks, deadline,
        attempt_milliseconds, concurrency, tokens, attempt_tokens, cost_micros,
        attempt_cost_micros, currency, pricing
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        id,
        root,
        plan.revision,
        plan.digest,
        plan.manifestVersion,
        plan.version,
        jsonEncode(plan.requiredChecks.toList()),
        _now + limits.time.inMilliseconds,
        limits.attemptTime.inMilliseconds,
        limits.maxConcurrent,
        limits.tokens,
        limits.attemptTokens,
        limits.costMicros,
        limits.attemptCostMicros,
        limits.currency,
        limits.pricing,
      ],
    );
    return id;
  }

  /// Appends a fresh attempt to a group, retaining all earlier attempts.
  String queue(String group, {required String candidate}) =>
      _transaction(() => _queue(group, candidate: candidate));

  String _queue(String group, {required String candidate}) {
    if (!isRunIdentifier(candidate)) throw ArgumentError('Invalid candidate');
    final available = _db.select(
      'SELECT id FROM run_groups WHERE id = ? AND cancelled = 0 '
      'AND accounting_blocked = 0 AND deadline > ?',
      [group, _now],
    );
    if (available.isEmpty) throw StateError('Group is unavailable');
    final attempt =
        _db.select(
              'SELECT COALESCE(MAX(attempt), 0) + 1 AS next FROM runs WHERE group_id = ? AND candidate = ?',
              [group, candidate],
            ).single['next']!
            as int;
    final id = _id();
    _db.execute(
      '''
      INSERT INTO runs (id, group_id, candidate, attempt, created)
      VALUES (?, ?, ?, ?, ?)
      ''',
      [id, group, candidate, attempt, _now],
    );
    _event(id, 'queued');
    return id;
  }

  /// Records the fail-closed preparation outcome when no runner is available.
  String recordUnavailable(String root, FrozenRunPlan plan) => _transaction(() {
    final group = createGroup(
      root: root,
      plan: plan,
      limits: RunLimits(
        time: const Duration(minutes: 1),
        attemptTime: const Duration(minutes: 1),
        maxConcurrent: 1,
        tokens: 0,
        attemptTokens: 0,
        costMicros: 0,
        attemptCostMicros: 0,
        currency: 'USD',
        pricing: 'disabled',
      ),
    );
    final run = _queue(group, candidate: 'standalone');
    _rejectUnqualified(run);
    return run;
  });

  /// Makes runner qualification failure a durable terminal outcome.
  void rejectUnqualified(String run) =>
      _transaction(() => _rejectUnqualified(run));

  void _rejectUnqualified(String run) {
    final row = _run(run);
    if (row['owner'] != null || row['outcome'] != null) {
      throw StateError('Attempt is no longer queued');
    }
    _finish(run, RunOutcome.preparationFailed, 'isolation_unavailable');
  }

  /// Atomically claims a prepared attempt using fresh independent attestation.
  ///
  /// The controller may claim again only by creating a new attempt. An expired
  /// lease still counts toward group concurrency until reconciled or recovered.
  RunLease? claimPrepared(
    RunnerQualificationReceipt qualification, {
    required Duration lease,
  }) => _transaction(() {
    if (lease < const Duration(milliseconds: 1)) {
      throw ArgumentError('Invalid lease duration');
    }
    final challenge = qualification.challenge;
    final now = _now;
    if (qualification.expiresAt.millisecondsSinceEpoch <= now) return null;
    final run = challenge.run;
    final row = _run(run);
    if (row['plan_digest'] != challenge.planDigest ||
        row['outcome'] != null ||
        row['owner'] != null ||
        row['cancelled'] == 1 ||
        row['accounting_blocked'] == 1 ||
        (row['deadline']! as int) <= now) {
      return null;
    }
    final active =
        _db
                .select(
                  '''
      SELECT COUNT(*) AS active FROM runs
      WHERE group_id = ? AND owner IS NOT NULL AND outcome IS NULL
      ''',
                  [row['group_id']],
                )
                .single['active']!
            as int;
    if (active >= (row['concurrency']! as int)) return null;
    final fence = _id();
    final deadline = min(
      row['deadline']! as int,
      now + (row['attempt_milliseconds']! as int),
    );
    _db.execute(
      '''
      UPDATE runs SET owner = ?, lease_until = ?, attempt_deadline = ?, started = ? WHERE id = ?
      ''',
      [
        fence,
        now + min(lease.inMilliseconds, deadline - now),
        deadline,
        now,
        run,
      ],
    );
    _event(run, 'runner_qualified', qualification.proofDigest);
    _event(run, 'started');
    return RunLease._(run, fence);
  });

  /// Renews a currently valid lease without extending the attempt deadline.
  bool renew(RunLease lease, Duration duration) => _transaction(() {
    if (duration < const Duration(milliseconds: 1)) {
      throw ArgumentError('Invalid lease duration');
    }
    final now = _now;
    _db.execute(
      '''
      UPDATE runs SET lease_until = MIN(attempt_deadline, ?)
      WHERE id = ? AND owner = ? AND lease_until > ? AND outcome IS NULL
      ''',
      [now + duration.inMilliseconds, lease.run, lease._fence, now],
    );
    return _db.updatedRows == 1;
  });

  /// Prevents new work and records cancellation requested for owned attempts.
  ///
  /// Cancelled running attempts remain owned until the controller confirms that
  /// their work actually stopped or recovery records an interruption.
  void cancelGroup(String group) => _transaction(() {
    _db.execute(
      'UPDATE run_groups SET cancelled = 1 WHERE id = ? AND cancelled = 0',
      [group],
    );
    if (_db.updatedRows == 0) return;
    final remaining = _db.select(
      'SELECT id, owner FROM runs WHERE group_id = ? AND outcome IS NULL',
      [group],
    );
    for (final row in remaining) {
      final run = row['id']! as String;
      if (row['owner'] == null) {
        _finish(run, RunOutcome.cancelled, 'cancelled_before_start');
      } else {
        _event(run, 'cancellation_requested');
      }
    }
  });

  /// Whether the owner must stop dispatching work and arrange cleanup.
  bool stopping(RunLease lease) {
    final row = _run(lease.run);
    return row['owner'] != lease._fence ||
        row['outcome'] != null ||
        row['cancelled'] == 1 ||
        row['accounting_blocked'] == 1 ||
        (row['lease_until']! as int) <= _now;
  }

  /// Reconciles lost leases and expired queues without reissuing work.
  int recoverExpired() => _transaction(() {
    final waiting = _db.select(
      '''
      SELECT runs.id FROM runs JOIN run_groups ON run_groups.id = runs.group_id
      WHERE outcome IS NULL AND owner IS NULL AND run_groups.deadline <= ?
      ''',
      [_now],
    );
    for (final row in waiting) {
      _finish(
        row['id']! as String,
        RunOutcome.budgetExhausted,
        'time_limit_before_start',
      );
    }
    final lost = _db.select(
      '''
      SELECT id FROM runs WHERE outcome IS NULL AND owner IS NOT NULL
      AND lease_until <= ?
      ''',
      [_now],
    );
    for (final row in lost) {
      _finish(
        row['id']! as String,
        RunOutcome.interrupted,
        'cleanup_unconfirmed',
      );
    }
    return waiting.length + lost.length;
  });

  /// Records one authoritative terminal outcome after owned work has stopped.
  void finish(RunLease lease, RunOutcome outcome) => _transaction(() {
    final row = _owned(lease, allowCancellation: true);
    if (outcome == RunOutcome.preparationFailed ||
        ((row['cancelled'] == 1 || row['accounting_blocked'] == 1) &&
            outcome == RunOutcome.completed)) {
      throw StateError('Attempt cannot finish with the requested outcome');
    }
    _finish(lease.run, outcome);
  });

  void _finish(String run, RunOutcome outcome, [String? reason]) {
    _db.execute(
      'UPDATE runs SET outcome = ?, reason = ?, finished = ? WHERE id = ?',
      [outcome.name, reason, _now, run],
    );
    _event(run, 'finished', outcome.name);
  }

  /// Reserves a conservative upper bound before a trusted gateway dispatches.
  ///
  /// Returns null when either cap would be exceeded. Outstanding reservations
  /// are always counted, including when a provider omits usage.
  String? reserve(
    RunLease lease, {
    required int upperTokens,
    required int upperCostMicros,
  }) => _transaction(() {
    if (!_validAmounts(upperTokens, upperCostMicros) ||
        upperTokens + upperCostMicros == 0) {
      throw ArgumentError('Invalid reservation');
    }
    final row = _owned(lease);
    if (row['accounting_blocked'] == 1) return null;
    final usage = _db
        .select(
          '''
      SELECT
        COALESCE(SUM(CASE WHEN r.run = ? THEN r.tokens ELSE 0 END), 0) AS run_tokens,
        COALESCE(SUM(CASE WHEN r.run = ? THEN r.cost_micros ELSE 0 END), 0) AS run_cost,
        COALESCE(SUM(r.tokens), 0) AS group_tokens,
        COALESCE(SUM(r.cost_micros), 0) AS group_cost
      FROM reservations r JOIN runs ON runs.id = r.run
      WHERE runs.group_id = ?
      ''',
          [lease.run, lease.run, row['group_id']],
        )
        .single;
    if ((usage['run_tokens']! as int) + upperTokens >
            (row['attempt_tokens']! as int) ||
        (usage['run_cost']! as int) + upperCostMicros >
            (row['attempt_cost_micros']! as int) ||
        (usage['group_tokens']! as int) + upperTokens >
            (row['tokens']! as int) ||
        (usage['group_cost']! as int) + upperCostMicros >
            (row['cost_micros']! as int)) {
      _event(lease.run, 'budget_blocked');
      return null;
    }
    final id = _id();
    _db.execute(
      '''
      INSERT INTO reservations (id, run, tokens, cost_micros) VALUES (?, ?, ?, ?)
      ''',
      [id, lease.run, upperTokens, upperCostMicros],
    );
    return id;
  });

  /// Records usage and reconciles reservations after confirmed accounting.
  ///
  /// Accounting may arrive after execution ends. Only the original owner may
  /// record it. Estimates and missing usage retain the admitted upper bound.
  void recordUsage(
    RunLease lease,
    String reservation, {
    required String source,
    required RunUsageStatus status,
    int? tokens,
    int? costMicros,
  }) => _transaction(() {
    final missing = status == RunUsageStatus.unavailable;
    if (!isRunIdentifier(source) ||
        (missing && (tokens != null || costMicros != null)) ||
        (!missing &&
            (tokens == null ||
                costMicros == null ||
                !_validAmounts(tokens, costMicros)))) {
      throw ArgumentError('Invalid usage observation');
    }
    final run = _run(lease.run);
    if (run['owner'] != lease._fence) {
      throw StateError('Attempt owner mismatch');
    }
    final held = _db
        .select(
          '''
      SELECT tokens, cost_micros, status FROM reservations
      WHERE id = ? AND run = ?
      ''',
          [reservation, lease.run],
        )
        .firstOrNull;
    if (held == null || held['status'] == RunUsageStatus.confirmed.name) {
      throw StateError('Reservation cannot be reconciled');
    }
    final confirmed = status == RunUsageStatus.confirmed;
    final overrun =
        confirmed &&
        (tokens! > (held['tokens']! as int) ||
            costMicros! > (held['cost_micros']! as int));
    if (overrun) {
      _blockAccounting(run['group_id']! as String);
      _event(lease.run, 'usage_bound_exceeded');
    }
    _db.execute(
      '''
      UPDATE reservations SET status = ?, source = ?, observed_tokens = ?,
        observed_cost_micros = ?, tokens = ?, cost_micros = ? WHERE id = ?
      ''',
      [
        status.name,
        source,
        tokens,
        costMicros,
        if (confirmed) tokens else held['tokens'],
        if (confirmed) costMicros else held['cost_micros'],
        reservation,
      ],
    );
  });

  void _blockAccounting(String group) {
    _db.execute(
      '''
      UPDATE run_groups SET accounting_blocked = 1
      WHERE id = ? AND accounting_blocked = 0
      ''',
      [group],
    );
    if (_db.updatedRows == 0) return;
    final pending = _db.select(
      '''
      SELECT id, owner FROM runs WHERE group_id = ? AND outcome IS NULL
      ''',
      [group],
    );
    for (final row in pending) {
      final run = row['id']! as String;
      if (row['owner'] == null) {
        _finish(run, RunOutcome.budgetExhausted, 'accounting_bound_exceeded');
      } else {
        _event(run, 'budget_blocked');
      }
    }
  }

  /// Persists one bounded, redacted observation from a trusted verifier.
  ///
  /// The candidate and plan digests must refer to the exact observation
  /// inputs. This method accepts observations through trusted controller
  /// code, outside the candidate execution boundary.
  void recordCheck(
    RunLease lease, {
    required String planDigest,
    required String candidateDigest,
    required String check,
    required CheckOutcome outcome,
    required Uint8List redactedEvidence,
  }) => _transaction(() {
    final run = _owned(lease);
    if (run['accounting_blocked'] == 1) {
      throw StateError('Attempt budget is unavailable');
    }
    if (planDigest != run['plan_digest'] ||
        !isRunDigest(candidateDigest) ||
        !_requiredChecks(run).contains(check)) {
      throw ArgumentError('Observation does not match the frozen plan');
    }
    if (redactedEvidence.isEmpty ||
        redactedEvidence.length > maxArtifactBytes) {
      throw ArgumentError('Invalid evidence size');
    }
    final usage = _db
        .select(
          '''
      SELECT COUNT(*) AS observations, COALESCE(SUM(bytes), 0) AS bytes
      FROM run_observations WHERE run = ?
      ''',
          [lease.run],
        )
        .single;
    if ((usage['observations']! as int) >= _maxObservations ||
        (usage['bytes']! as int) + redactedEvidence.length >
            _maxEvidenceBytes) {
      throw StateError('Attempt evidence limit reached');
    }
    final digest = digestRunBytes(redactedEvidence);
    _db.execute(
      '''
      INSERT INTO run_artifacts (digest, content) VALUES (?, ?)
      ON CONFLICT(digest) DO NOTHING
      ''',
      [digest, redactedEvidence],
    );
    final now = _now;
    _db.execute(
      '''
      INSERT INTO run_observations (
        run, check_id, candidate_digest, outcome, time, digest, expires, bytes
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        lease.run,
        check,
        candidateDigest,
        outcome.name,
        now,
        digest,
        now + evidenceRetention.inMilliseconds,
        redactedEvidence.length,
      ],
    );
    _event(lease.run, 'check_recorded', check);
  });

  /// Derives and saves the verdict separately from the execution outcome.
  ///
  /// Only the successful owner may finalize, and all selected observations
  /// must bind to the same candidate. Required contradictory observations
  /// are retained and make a result flaky.
  RunVerdict publishVerdict(
    RunLease lease, {
    required String candidateDigest,
  }) => _transaction(() {
    if (!isRunDigest(candidateDigest)) {
      throw ArgumentError('Invalid candidate digest');
    }
    final run = _run(lease.run);
    if (run['accounting_blocked'] == 1 ||
        run['outcome'] != RunOutcome.completed.name ||
        run['owner'] != lease._fence ||
        run['verdict'] != null) {
      throw StateError('Attempt cannot publish a verdict');
    }
    final observations = _db.select(
      '''
      SELECT obs.check_id, obs.outcome, obs.expires, blobs.digest
      FROM run_observations obs
      LEFT JOIN run_artifacts blobs ON blobs.digest = obs.digest
      WHERE obs.run = ? AND obs.candidate_digest = ?
      ''',
      [lease.run, candidateDigest],
    );
    final results = <String, Set<String>>{};
    final supportedPasses = <String>{};
    final now = _now;
    for (final row in observations) {
      final id = row['check_id']! as String;
      final outcome = row['outcome']! as String;
      (results[id] ??= {}).add(outcome);
      if (outcome == CheckOutcome.passed.name &&
          row['digest'] != null &&
          (row['expires']! as int) > now) {
        supportedPasses.add(id);
      }
    }
    final required = _requiredChecks(run);
    final verdict = switch (results.values) {
      final values
          when values.any(
            (outcomes) =>
                outcomes.contains(CheckOutcome.passed.name) &&
                outcomes.length > 1,
          ) =>
        RunVerdict.flaky,
      final values
          when values.any(
            (outcomes) => outcomes.contains(CheckOutcome.failed.name),
          ) =>
        RunVerdict.failed,
      _ when required.every(supportedPasses.contains) => RunVerdict.verified,
      _ => RunVerdict.incomplete,
    };
    _db.execute(
      'UPDATE runs SET candidate_digest = ?, verdict = ? WHERE id = ?',
      [candidateDigest, verdict.name, lease.run],
    );
    _event(lease.run, 'verdict_published', verdict.name);
    return verdict;
  });

  /// Prunes expired artifact content while preserving digests and verdicts.
  int pruneExpiredEvidence() => _transaction(() {
    _db.execute(
      '''
      DELETE FROM run_artifacts WHERE NOT EXISTS (
        SELECT 1 FROM run_observations
        WHERE run_observations.digest = run_artifacts.digest
          AND run_observations.expires > ?
      )
      ''',
      [_now],
    );
    return _db.updatedRows;
  });

  /// Lists recent attempts for a canonical project root.
  List<Map<String, Object?>> list(String root) => [
    for (final row in _db.select(
      '''
      SELECT runs.id, group_id, candidate, attempt, created, started, finished, outcome,
        reason, verdict, candidate_digest, revision, plan_digest,
        manifest_version, plan_version, evidence_version
      FROM runs JOIN run_groups ON run_groups.id = runs.group_id
      WHERE root = ? ORDER BY created DESC, runs.rowid DESC LIMIT 100
      ''',
      [root],
    ))
      _summary(row),
  ];

  /// Returns one project-scoped attempt without loading evidence or usage.
  Map<String, Object?>? status(String root, String run) {
    final row = _db
        .select(
          '''
      SELECT runs.*, groups.revision, groups.plan_digest, groups.manifest_version, groups.plan_version
      FROM runs JOIN run_groups groups ON groups.id = runs.group_id
      WHERE groups.root = ? AND runs.id = ?
      ''',
          [root, run],
        )
        .firstOrNull;
    return row == null ? null : _summary(row);
  }

  /// Returns one attempt with bounded evidence metadata, never raw output.
  Map<String, Object?>? inspect(String root, String run) {
    final row = _db
        .select(
          '''
      SELECT runs.*, groups.revision, groups.plan_digest, groups.required_checks,
        groups.manifest_version, groups.plan_version,
        groups.cancelled, groups.accounting_blocked, groups.currency, groups.pricing
      FROM runs JOIN run_groups groups ON groups.id = runs.group_id
      WHERE groups.root = ? AND runs.id = ?
      ''',
          [root, run],
        )
        .firstOrNull;
    if (row == null) return null;
    final now = _now;
    return {
      ..._summary(row),
      'requiredChecks': _requiredChecks(row),
      'cancellationRequested': row['cancelled'] == 1,
      'accountingBlocked': row['accounting_blocked'] == 1,
      'currency': row['currency'],
      'pricing': row['pricing'],
      'checks': [
        for (final observation in _db.select(
          '''
          SELECT check_id, candidate_digest, outcome, time, obs.digest,
            content.digest IS NOT NULL AND expires > ? AS available
          FROM run_observations obs
          LEFT JOIN run_artifacts content ON content.digest = obs.digest
          WHERE run = ? ORDER BY obs.id LIMIT 1000
          ''',
          [now, run],
        ))
          {
            'check': observation['check_id'],
            'candidateDigest': observation['candidate_digest'],
            'outcome': observation['outcome'],
            'time': observation['time'],
            'digest': observation['digest'],
            'available': observation['available'] == 1,
          },
      ],
      'usage': [
        for (final usage in _db.select(
          '''
          SELECT status, source, observed_tokens, observed_cost_micros,
            tokens, cost_micros FROM reservations WHERE run = ?
          ORDER BY rowid LIMIT 1000
          ''',
          [run],
        ))
          {
            'status': usage['status'],
            'source': usage['source'],
            'tokens': usage['observed_tokens'],
            'costMicros': usage['observed_cost_micros'],
            'chargedTokens': usage['tokens'],
            'chargedCostMicros': usage['cost_micros'],
          },
      ],
    };
  }

  /// Replays the next page of ordered run events, scoped to the project.
  List<Map<String, Object?>> events(String root, String run, {int after = 0}) =>
      [
        for (final event in _db.select(
          '''
      SELECT events.sequence, events.time, events.kind, events.value
      FROM run_events events JOIN runs ON runs.id = events.run
      JOIN run_groups ON run_groups.id = runs.group_id
      WHERE run_groups.root = ? AND events.run = ? AND events.sequence > ?
      ORDER BY events.sequence LIMIT 200
      ''',
          [root, run, after],
        ))
          Map<String, Object?>.of(event),
      ];

  static List<String> _requiredChecks(sqlite.Row row) =>
      (jsonDecode(row['required_checks']! as String) as List<Object?>)
          .cast<String>();

  static Map<String, Object?> _summary(sqlite.Row row) => {
    'run': row['id'],
    'group': row['group_id'],
    'candidate': row['candidate'],
    'attempt': row['attempt'],
    'revision': row['revision'],
    'planDigest': row['plan_digest'],
    'manifestVersion': _readVersion(row['manifest_version'], 'manifest', 2),
    'planVersion': _readVersion(row['plan_version'], 'plan', 1),
    'evidenceVersion': _readVersion(row['evidence_version'], 'evidence', 1),
    'candidateDigest': row['candidate_digest'],
    'created': row['created'],
    'started': row['started'],
    'finished': row['finished'],
    'outcome': row['outcome'],
    'reason': row['reason'],
    'verdict': row['verdict'],
  };

  static int _readVersion(Object? value, String format, int latest) {
    if (value is! int || value < 1 || value > latest) {
      throw UnsupportedRunFormat(format);
    }
    return value;
  }

  int get _now => _clock().millisecondsSinceEpoch;

  static String _id() => List.generate(
    16,
    (_) => _random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  T _transaction<T>(T Function() work) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = work();
      _db.execute('COMMIT');
      return result;
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  sqlite.Row _run(String run) =>
      _db
          .select(
            '''
    SELECT runs.*, run_groups.root, run_groups.revision, run_groups.plan_digest,
      run_groups.required_checks, run_groups.deadline, run_groups.attempt_milliseconds,
      run_groups.currency, run_groups.pricing, run_groups.concurrency,
      run_groups.tokens, run_groups.attempt_tokens, run_groups.cost_micros,
      run_groups.attempt_cost_micros, run_groups.cancelled, run_groups.accounting_blocked
    FROM runs JOIN run_groups ON run_groups.id = runs.group_id
    WHERE runs.id = ?
    ''',
            [run],
          )
          .firstOrNull ??
      (throw StateError('Unknown attempt'));

  sqlite.Row _owned(RunLease lease, {bool allowCancellation = false}) {
    final row = _run(lease.run);
    if (row['owner'] != lease._fence ||
        row['outcome'] != null ||
        (!allowCancellation && row['cancelled'] == 1) ||
        (row['lease_until']! as int) <= _now) {
      throw StateError('Attempt lease is unavailable');
    }
    return row;
  }

  void _event(String run, String kind, [String? value]) {
    _db.execute(
      '''
      INSERT INTO run_events (run, sequence, time, kind, value)
      SELECT ?, COALESCE(MAX(sequence), 0) + 1, ?, ?, ?
      FROM run_events WHERE run = ?
      ''',
      [run, _now, kind, value, run],
    );
  }
}

const _addFormatVersions = '''
  ALTER TABLE run_groups ADD COLUMN manifest_version INTEGER NOT NULL DEFAULT 1;
  ALTER TABLE run_groups ADD COLUMN plan_version INTEGER NOT NULL DEFAULT 1;
  ALTER TABLE runs ADD COLUMN evidence_version INTEGER NOT NULL DEFAULT 1;
''';

const _schema = '''
  CREATE TABLE IF NOT EXISTS run_groups (
    id TEXT PRIMARY KEY, root TEXT NOT NULL, revision TEXT NOT NULL,
    plan_digest TEXT NOT NULL, required_checks TEXT NOT NULL,
    manifest_version INTEGER NOT NULL, plan_version INTEGER NOT NULL,
    deadline INTEGER NOT NULL, attempt_milliseconds INTEGER NOT NULL,
    concurrency INTEGER NOT NULL, tokens INTEGER NOT NULL,
    attempt_tokens INTEGER NOT NULL, cost_micros INTEGER NOT NULL,
    attempt_cost_micros INTEGER NOT NULL, currency TEXT NOT NULL,
    pricing TEXT NOT NULL, cancelled INTEGER NOT NULL DEFAULT 0,
    accounting_blocked INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE IF NOT EXISTS runs (
    id TEXT PRIMARY KEY, group_id TEXT NOT NULL REFERENCES run_groups(id),
    candidate TEXT NOT NULL, attempt INTEGER NOT NULL, created INTEGER NOT NULL,
    owner TEXT, lease_until INTEGER, attempt_deadline INTEGER, started INTEGER, finished INTEGER,
    outcome TEXT, reason TEXT, verdict TEXT, candidate_digest TEXT,
    evidence_version INTEGER NOT NULL DEFAULT 1,
    UNIQUE(group_id, candidate, attempt)
  );
  CREATE INDEX IF NOT EXISTS run_groups_root ON run_groups(root);
  CREATE TABLE IF NOT EXISTS run_events (
    run TEXT NOT NULL REFERENCES runs(id), sequence INTEGER NOT NULL,
    time INTEGER NOT NULL, kind TEXT NOT NULL, value TEXT,
    PRIMARY KEY(run, sequence)
  );
  CREATE TABLE IF NOT EXISTS reservations (
    id TEXT PRIMARY KEY, run TEXT NOT NULL REFERENCES runs(id),
    tokens INTEGER NOT NULL, cost_micros INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'unavailable',
    source TEXT, observed_tokens INTEGER, observed_cost_micros INTEGER
  );
  CREATE INDEX IF NOT EXISTS reservations_run ON reservations(run);
  CREATE TABLE IF NOT EXISTS run_artifacts (digest TEXT PRIMARY KEY, content BLOB NOT NULL);
  CREATE TABLE IF NOT EXISTS run_observations (
    id INTEGER PRIMARY KEY, run TEXT NOT NULL REFERENCES runs(id),
    check_id TEXT NOT NULL, candidate_digest TEXT NOT NULL, outcome TEXT NOT NULL,
    time INTEGER NOT NULL, digest TEXT NOT NULL, expires INTEGER NOT NULL, bytes INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS run_observations_run ON run_observations(run);
  CREATE INDEX IF NOT EXISTS run_observations_digest ON run_observations(digest, expires);
''';
