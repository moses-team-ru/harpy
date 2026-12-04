import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:harpy/src/runs/frozen_run_plan.dart';
import 'package:harpy/src/runs/run_store.dart';
import 'package:harpy/src/runs/runner_qualification.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late RunStore store;
  late RunStore second;
  late DateTime now;
  const root = '/fixture-project';
  const candidate =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const otherCandidate =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const duration = Duration(minutes: 1);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('harpy-run-test-');
    final database = path.join(temp.path, 'index.sqlite');
    now = DateTime.utc(2026);
    store = RunStore(databasePath: database, clock: () => now);
    second = RunStore(databasePath: database, clock: () => now);
  });
  tearDown(() {
    store.close();
    second.close();
    temp.deleteSync(recursive: true);
  });

  RunLimits limits({int concurrent = 2}) => RunLimits(
    time: const Duration(minutes: 5),
    attemptTime: const Duration(minutes: 3),
    maxConcurrent: concurrent,
    tokens: 10,
    attemptTokens: 10,
    costMicros: 100,
    attemptCostMicros: 100,
    currency: 'USD',
    pricing: 'fixture-v1',
  );

  Map<String, Object?> planFixture() => {
    'version': 1,
    'revision': 'cccccccccccccccccccccccccccccccccccccccc',
    'documents': {'manifest.json': candidate},
    'checks': {
      'allow-read': ['known-tool', 'allow'],
      'deny-read': ['known-tool', 'deny'],
    },
    'acceptance': [
      {
        'id': 'authorized',
        'checks': ['allow-read'],
      },
      {
        'id': 'unauthorized',
        'checks': ['deny-read'],
      },
    ],
  };

  FrozenRunPlan plan() => FrozenRunPlan.fromResolved(planFixture());

  Future<RunLease?> claim(RunStore state, String run) async {
    final qualifier = RunnerQualifier(
      registeredWorkers: {
        'fixture-worker': (
          imageDigest: candidate,
          toolchainDigest: otherCandidate,
        ),
      },
      clock: () => now,
      verifyProof: (challenge) => RunnerIsolationProof(
        origin: RunnerProofOrigin.deploymentAttestation,
        challengeDigest: challenge.digest,
        worker: challenge.worker,
        artifacts: challenge.artifacts,
        effectivePlanDigest: challenge.planDigest,
        effectivePolicyDigest: challenge.policyDigest,
        attestationDigest: candidate,
        candidateEnvironment: candidate,
        verifierEnvironment: otherCandidate,
        observedAt: now,
        expiresAt: challenge.deadline,
        controls: RunnerIsolationControl.values.toSet(),
      ),
    );
    final decision = await qualifier.qualify(
      worker: 'fixture-worker',
      run: run,
      plan: plan(),
      policyDigest: otherCandidate,
    );
    return state.claimPrepared(decision.receipt!, lease: duration);
  }

  void observe(
    RunLease lease,
    FrozenRunPlan frozen,
    String check, {
    String digest = candidate,
    CheckOutcome outcome = CheckOutcome.passed,
  }) => store.recordCheck(
    lease,
    planDigest: frozen.digest,
    candidateDigest: digest,
    check: check,
    outcome: outcome,
    redactedEvidence: Uint8List.fromList(
      utf8.encode('redacted fixture observation'),
    ),
  );

  test('freezes immutable coverage and hashes each check definition', () async {
    final fixture = planFixture();
    final frozen = FrozenRunPlan.fromResolved(fixture);
    expect(
      FrozenRunPlan.fromResolved(
        Map.fromEntries(fixture.entries.toList().reversed),
      ).digest,
      frozen.digest,
    );
    (fixture['checks']! as Map<String, List<String>>)['deny-read']!.add(
      'extra',
    );
    expect(FrozenRunPlan.fromResolved(fixture).digest, isNot(frozen.digest));
    expect(frozen.requiredChecks, {'allow-read', 'deny-read'});
    expect(() => frozen.requiredChecks.add('outside'), throwsUnsupportedError);
    expect(
      FrozenRunPlan.fromResolved({
        ...planFixture(),
        'manifestVersion': 1,
      }).digest,
      frozen.digest,
    );
    final upgraded = FrozenRunPlan.fromResolved({
      ...planFixture(),
      'manifestVersion': 2,
    });
    expect(upgraded.manifestVersion, 2);
    expect(upgraded.version, 1);
    expect(upgraded.digest, isNot(frozen.digest));
  });

  test(
    'run-evidence-readback-v1 upgrades the index without recalculating the verdict',
    () async {
      final database = path.join(temp.path, 'prior.sqlite');
      final original = RunStore(databasePath: database, clock: () => now);
      final frozen = plan();
      final group = original.createGroup(
        root: root,
        plan: frozen,
        limits: limits(),
      );
      final run = original.queue(group, candidate: 'primary');
      final lease = (await claim(original, run))!;
      for (final check in frozen.requiredChecks) {
        original.recordCheck(
          lease,
          planDigest: frozen.digest,
          candidateDigest: candidate,
          check: check,
          outcome: CheckOutcome.passed,
          redactedEvidence: Uint8List.fromList(utf8.encode('legacy fixture')),
        );
      }
      original.finish(lease, RunOutcome.completed);
      expect(
        original.publishVerdict(lease, candidateDigest: candidate),
        RunVerdict.verified,
      );
      final prior = original.inspect(root, run);
      original.close();
      sqlite.sqlite3.open(database)
        ..execute('ALTER TABLE run_groups DROP COLUMN manifest_version')
        ..execute('ALTER TABLE run_groups DROP COLUMN plan_version')
        ..execute('ALTER TABLE runs DROP COLUMN evidence_version')
        ..execute('PRAGMA user_version = 1')
        ..close();

      final upgraded = RunStore(databasePath: database, clock: () => now);
      try {
        expect(upgraded.inspect(root, run), prior);
        expect(
          upgraded.status(root, run),
          allOf(
            containsPair('manifestVersion', 1),
            containsPair('planVersion', 1),
            containsPair('evidenceVersion', 1),
            containsPair('planDigest', frozen.digest),
            containsPair('verdict', 'verified'),
          ),
        );
        sqlite.sqlite3.open(database)
          ..execute('UPDATE runs SET evidence_version = 2 WHERE id = ?', [run])
          ..close();
        expect(
          () => upgraded.inspect(root, run),
          throwsA(
            isA<UnsupportedRunFormat>().having(
              (error) => error.format,
              'format',
              'evidence',
            ),
          ),
        );
      } finally {
        upgraded.close();
      }
    },
  );

  test(
    'records isolation rejection atomically and replays from another client',
    () async {
      final run = store.recordUnavailable(root, plan());
      expect(
        second.inspect(root, run),
        containsPair('outcome', 'preparationFailed'),
      );
      expect(
        second.inspect(root, run),
        containsPair('reason', 'isolation_unavailable'),
      );
      expect(second.inspect(root, run), containsPair('verdict', null));
      expect(second.list(root).single['run'], run);
      expect(second.list('/other'), isEmpty);
      expect(second.inspect('/other', run), isNull);
      expect(second.events('/other', run), isEmpty);
      expect(
        second.events(root, run, after: 1).single,
        containsPair('kind', 'finished'),
      );
      expect(await claim(second, run), isNull);
    },
  );

  test(
    'rejects an already queued attempt before a runner can claim it',
    () async {
      final group = store.createGroup(
        root: root,
        plan: plan(),
        limits: limits(),
      );
      final run = store.queue(group, candidate: 'primary');
      second.rejectUnqualified(run);

      expect(
        store.inspect(root, run),
        containsPair('reason', 'isolation_unavailable'),
      );
      expect(await claim(store, run), isNull);
      expect(() => second.rejectUnqualified(run), throwsStateError);
    },
  );

  test('fences terminal state and preserves separate retry attempts', () async {
    final group = store.createGroup(root: root, plan: plan(), limits: limits());
    final first = store.queue(group, candidate: 'primary');
    final lease = (await claim(store, first))!;
    now = now.add(duration);
    expect(second.recoverExpired(), 1);
    expect(second.recoverExpired(), 0);
    expect(
      second.inspect(root, first),
      containsPair('reason', 'cleanup_unconfirmed'),
    );
    expect(() => store.finish(lease, RunOutcome.completed), throwsStateError);
    expect(store.renew(lease, duration), isFalse);
    expect(await claim(second, first), isNull);
    final retry = second.queue(group, candidate: 'primary');
    expect(store.inspect(root, retry), containsPair('attempt', 2));
    expect(store.inspect(root, first), containsPair('outcome', 'interrupted'));
  });

  test(
    'cancellation holds owned work until confirmed and skips queued work',
    () async {
      final group = store.createGroup(
        root: root,
        plan: plan(),
        limits: limits(concurrent: 1),
      );
      final first = store.queue(group, candidate: 'primary');
      final queued = store.queue(group, candidate: 'alternative');
      final lease = (await claim(store, first))!;
      expect(await claim(second, queued), isNull);
      second.cancelGroup(group);
      expect(store.stopping(lease), isTrue);
      expect(
        store.inspect(root, queued),
        containsPair('reason', 'cancelled_before_start'),
      );
      expect(store.inspect(root, first), containsPair('outcome', null));
      expect(() => store.finish(lease, RunOutcome.completed), throwsStateError);
      store.finish(lease, RunOutcome.cancelled);
      expect(second.inspect(root, first), containsPair('outcome', 'cancelled'));
      expect(() => second.queue(group, candidate: 'primary'), throwsStateError);
    },
  );

  test(
    'counts both reserved and unconfirmed usage against shared budgets',
    () async {
      final group = store.createGroup(
        root: root,
        plan: plan(),
        limits: limits(),
      );
      final a = (await claim(store, store.queue(group, candidate: 'a')))!;
      final b = (await claim(second, second.queue(group, candidate: 'b')))!;
      final reserved = store.reserve(a, upperTokens: 6, upperCostMicros: 60)!;
      expect(second.reserve(b, upperTokens: 5, upperCostMicros: 50), isNull);
      store.recordUsage(
        a,
        reserved,
        source: 'provider',
        status: RunUsageStatus.estimated,
        tokens: 1,
        costMicros: 10,
      );
      expect(second.reserve(b, upperTokens: 5, upperCostMicros: 50), isNull);
      store
        ..recordUsage(
          a,
          reserved,
          source: 'provider',
          status: RunUsageStatus.unavailable,
        )
        ..finish(a, RunOutcome.interrupted);
      expect(second.reserve(b, upperTokens: 5, upperCostMicros: 50), isNull);
      store.recordUsage(
        a,
        reserved,
        source: 'provider',
        status: RunUsageStatus.confirmed,
        tokens: 5,
        costMicros: 50,
      );
      expect(second.reserve(b, upperTokens: 5, upperCostMicros: 50), isNotNull);
      expect(
        () => store.recordUsage(
          a,
          reserved,
          source: 'provider',
          status: RunUsageStatus.confirmed,
          tokens: 5,
          costMicros: 50,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'requires complete candidate-bound evidence and withholds verdict while running',
    () async {
      final frozen = plan();
      final group = store.createGroup(
        root: root,
        plan: frozen,
        limits: limits(),
      );
      final run = store.queue(group, candidate: 'primary');
      final lease = (await claim(store, run))!;
      observe(lease, frozen, 'allow-read');
      observe(lease, frozen, 'deny-read', digest: otherCandidate);
      expect(() => observe(lease, frozen, 'unknown'), throwsArgumentError);
      expect(
        () => store.publishVerdict(lease, candidateDigest: candidate),
        throwsStateError,
      );
      store.finish(lease, RunOutcome.completed);
      expect(
        store.publishVerdict(lease, candidateDigest: candidate),
        RunVerdict.incomplete,
      );
      expect(store.inspect(root, run), containsPair('verdict', 'incomplete'));
      expect(
        () => store.publishVerdict(lease, candidateDigest: otherCandidate),
        throwsStateError,
      );
    },
  );

  test(
    'run-budget-overrun-v1 stops group admission and retains billed usage',
    () async {
      final group = store.createGroup(
        root: root,
        plan: plan(),
        limits: limits(),
      );
      final a = (await claim(store, store.queue(group, candidate: 'a')))!;
      final b = (await claim(second, second.queue(group, candidate: 'b')))!;
      final queued = second.queue(group, candidate: 'later');
      final reservation = store.reserve(
        a,
        upperTokens: 4,
        upperCostMicros: 30,
      )!;
      store.recordUsage(
        a,
        reservation,
        source: 'provider',
        status: RunUsageStatus.confirmed,
        tokens: 5,
        costMicros: 40,
      );
      expect(second.stopping(b), isTrue);
      expect(second.reserve(b, upperTokens: 1, upperCostMicros: 1), isNull);
      expect(await claim(second, queued), isNull);
      expect(
        second.inspect(root, queued),
        containsPair('outcome', 'budgetExhausted'),
      );
      expect(() => second.queue(group, candidate: 'later'), throwsStateError);
      expect(() => store.finish(a, RunOutcome.completed), throwsStateError);
      store.finish(a, RunOutcome.budgetExhausted);
      final report = second.inspect(root, a.run)!;
      expect(report['accountingBlocked'], isTrue);
      expect(report['outcome'], 'budgetExhausted');
      expect(report['usage'], contains(containsPair('chargedCostMicros', 40)));
      expect(
        second.events(root, a.run),
        contains(containsPair('kind', 'usage_bound_exceeded')),
      );
    },
  );

  test(
    'preserves flaky attempts and evidence expiry without changing verdicts',
    () async {
      final frozen = plan();
      final group = store.createGroup(
        root: root,
        plan: frozen,
        limits: limits(),
      );
      final unstable = store.queue(group, candidate: 'unstable');
      final flaky = (await claim(store, unstable))!;
      observe(flaky, frozen, 'allow-read');
      observe(flaky, frozen, 'deny-read');
      observe(flaky, frozen, 'deny-read', outcome: CheckOutcome.failed);
      store.finish(flaky, RunOutcome.completed);
      expect(
        store.publishVerdict(flaky, candidateDigest: candidate),
        RunVerdict.flaky,
      );

      final stable = store.queue(group, candidate: 'stable');
      final verified = (await claim(store, stable))!;
      observe(verified, frozen, 'allow-read');
      observe(verified, frozen, 'deny-read');
      store.finish(verified, RunOutcome.completed);
      expect(
        store.publishVerdict(verified, candidateDigest: candidate),
        RunVerdict.verified,
      );
      final observations =
          second.inspect(root, unstable)!['checks']! as List<Object?>;
      expect(observations, hasLength(3));
      expect(
        observations.cast<Map<String, Object?>>().every(
          (row) => row['available'] == true,
        ),
        isTrue,
      );

      now = now.add(RunStore.evidenceRetention);
      expect(
        second.pruneExpiredEvidence(),
        1,
      ); // Identical evidence is stored once.
      final report = store.inspect(root, unstable)!;
      expect(report['verdict'], 'flaky');
      expect(
        (report['checks']! as List<Map<String, Object?>>).every(
          (row) => row['available'] == false,
        ),
        isTrue,
      );
      expect(store.inspect(root, stable), containsPair('verdict', 'verified'));
    },
  );
}
