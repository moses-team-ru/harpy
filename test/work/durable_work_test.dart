import 'dart:io';
import 'dart:isolate';

import 'package:harpy/src/work/durable_scheduled_task.dart';
import 'package:harpy/src/work/durable_work.dart';
import 'package:test/test.dart';

DurableJobDefinition definition({
  String operation = 'record',
  int version = 1,
  DurableEffect effect = DurableEffect.local,
  int maxAttempts = 3,
  Duration retryDelay = Duration.zero,
}) => DurableJobDefinition(
  operation: operation,
  version: version,
  effect: effect,
  maxAttempts: maxAttempts,
  retryDelay: retryDelay,
  validate: (payload) => payload['count'] is int,
);

DurableWorkQueue _workerQueue(String databasePath) =>
    DurableWorkQueue(databasePath: databasePath, definitions: [definition()]);

Future<List<String>> _runWorker(String databasePath) => Isolate.run(() {
  final queue = _workerQueue(databasePath);
  final done = <String>[];
  while (true) {
    final lease = queue.claim();
    if (lease == null) break;
    queue.completeLocal(lease, (transaction) {
      transaction.database.execute('INSERT INTO effects (id) VALUES (?)', [
        lease.job.id,
      ]);
      return null;
    });
    done.add(lease.job.id);
  }
  return done;
});

Matcher workError(DurableWorkErrorCode code) =>
    isA<DurableWorkException>().having((error) => error.code, 'code', code);

void main() {
  late Directory directory;
  late String databasePath;
  late DateTime now;
  const tenant = 'tenant-a';
  const payload = {'count': 1};

  setUp(() {
    directory = Directory.systemTemp.createTempSync('harpy-durable-');
    databasePath = '${directory.path}/jobs.sqlite';
    now = DateTime.utc(2026);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  DurableWorkQueue queue([List<DurableJobDefinition>? definitions]) =>
      DurableWorkQueue(
        databasePath: databasePath,
        definitions: definitions ?? [definition()],
        clock: () => now,
        leaseDuration: const Duration(seconds: 1),
      )..initialize();

  DurableJobSnapshot enqueue(
    DurableWorkQueue target, {
    String operation = 'record',
    int version = 1,
    String? key,
  }) => target.enqueue(
    tenantId: tenant,
    operation: operation,
    version: version,
    payload: payload,
    deduplicationKey: key,
  );

  test('scopes canonical dedupe and schedules to stable occurrences', () {
    final target = queue();
    final first = target.enqueue(
      tenantId: tenant,
      operation: 'record',
      version: 1,
      payload: const {
        'count': 1,
        'options': {'b': 2, 'a': 1},
      },
      deduplicationKey: 'same',
      secretReferences: const {'fixture': 'env:NOT_A_SECRET_VALUE'},
    );
    final peer = queue();
    final repeated = peer.enqueue(
      tenantId: tenant,
      operation: 'record',
      version: 1,
      payload: const {
        'options': {'a': 1, 'b': 2},
        'count': 1,
      },
      deduplicationKey: 'same',
      secretReferences: const {'fixture': 'env:NOT_A_SECRET_VALUE'},
    );
    expect(repeated.id, first.id);
    expect(
      () => enqueue(peer, key: 'same'),
      throwsA(workError(DurableWorkErrorCode.idempotencyConflict)),
    );
    expect(peer.read(tenantId: 'tenant-b', id: first.id), isNull);
    final occurrence = now.add(const Duration(hours: 1));
    DurableJobSnapshot schedule(DurableWorkQueue queue, DateTime at) =>
        queue.enqueueOccurrence(
          tenantId: tenant,
          scheduleId: 'daily',
          occurrence: at,
          operation: 'record',
          version: 1,
          payload: payload,
        );
    expect(
      schedule(target, occurrence).id,
      schedule(peer, occurrence.toLocal()).id,
    );
    expect(
      schedule(target, occurrence).id,
      isNot(schedule(target, occurrence.add(const Duration(days: 1))).id),
    );
    final claimed = target.claim()!;
    expect(claimed.secretReferences['fixture'], 'env:NOT_A_SECRET_VALUE');
    expect(target.claim(), isNull);
  });

  test('fences stale workers and rolls back both effects and outbox', () {
    final remote = definition(
      operation: 'notify',
      effect: DurableEffect.remote,
    );
    final target = queue([definition(), remote]);
    final scheduled = enqueue(target, key: 'local');
    target.transaction((transaction) {
      transaction.database.execute(
        'CREATE TABLE effects (id TEXT PRIMARY KEY)',
      );
    });
    final stale = target.claim()!;
    now = now.add(const Duration(seconds: 1));
    final peer = queue([definition(), remote]);
    final current = peer.claim()!;
    expect(current.job.id, stale.job.id);
    expect(current.job.attempts, 2);
    expect(
      () => target.completeLocal(stale, (_) => fail('stale worker executed')),
      throwsA(workError(DurableWorkErrorCode.leaseLost)),
    );

    void insert(DurableWorkTransaction transaction) {
      transaction.database.execute('INSERT INTO effects VALUES (?)', [
        'effect',
      ]);
      transaction.enqueue(
        tenantId: tenant,
        operation: 'notify',
        version: 1,
        payload: payload,
        deduplicationKey: scheduled.id,
      );
    }

    expect(
      () => peer.completeLocal(current, (transaction) {
        insert(transaction);
        throw StateError('simulated rollback');
      }),
      throwsStateError,
    );
    expect(peer.claim(operation: 'notify'), isNull);
    expect(
      peer.read(tenantId: tenant, id: scheduled.id)!.state,
      DurableJobState.leased,
    );
    final completed = peer.completeLocal(current, (transaction) {
      insert(transaction);
      return {'done': true};
    });
    expect(completed.state, DurableJobState.succeeded);
    expect(enqueue(target, key: 'local').result, {'done': true});
    expect(peer.claim(operation: 'notify'), isNotNull);
    now = now.add(const Duration(days: 30));
    expect(target.pruneResults(tenantId: tenant, before: now), 1);
    expect(enqueue(target, key: 'local').id, scheduled.id);
    expect(enqueue(target, key: 'local').result, isNull);
  });

  test(
    'quarantines unsupported versions and audits scoped operator recovery',
    () {
      final original = queue([definition(maxAttempts: 1)]);
      final submitted = enqueue(original, key: 'v1');
      final rollout = queue([definition(version: 2)]);
      expect(rollout.claim(), isNull);
      expect(
        rollout.unresolved(tenantId: tenant).single.state,
        DurableJobState.quarantined,
      );
      const decision = DurableRecoveryDecision(
        actor: 'maintainer',
        reason: 'OPS-7',
      );
      DurableJobSnapshot recover(DurableWorkQueue store, String owner) =>
          store.recover(
            tenantId: owner,
            id: submitted.id,
            decision: decision,
            authorize: (decision, snapshot) => decision.actor == 'maintainer',
          );
      expect(
        () => recover(rollout, tenant),
        throwsA(workError(DurableWorkErrorCode.recoveryDenied)),
      );
      expect(
        () => recover(original, 'other-tenant'),
        throwsA(workError(DurableWorkErrorCode.recoveryDenied)),
      );
      expect(recover(original, tenant).state, DurableJobState.queued);
      expect(original.fail(original.claim()!).state, DurableJobState.dead);
      expect(
        original
            .audit(tenantId: tenant, id: submitted.id)
            .map((entry) => entry.transition),
        ['dead', 'requeued', 'quarantined'],
      );
      expect(original.audit(tenantId: 'other', id: submitted.id), isEmpty);
    },
  );

  test('reconciles uncertain remote effects and retries with a stable key', () {
    final target = queue([
      definition(operation: 'remote', effect: DurableEffect.remote),
      definition(
        operation: 'idempotent',
        effect: DurableEffect.idempotentRemote,
        retryDelay: const Duration(milliseconds: 100),
      ),
    ]);
    final remote = enqueue(target, operation: 'remote');
    final attempt = target.claim(operation: 'remote')!;
    expect(target.beginRemote(attempt), remote.id);
    now = now.add(const Duration(seconds: 1));
    expect(target.claim(operation: 'remote'), isNull);
    expect(
      target.unresolved(tenantId: tenant).single.state,
      DurableJobState.uncertain,
    );
    final reconciled = target.reconcile(
      tenantId: tenant,
      id: remote.id,
      decision: const DurableRecoveryDecision(
        actor: 'operator',
        reason: 'OPS-12',
      ),
      reconciliation: DurableReconciliation.applied,
      authorize: (_, _) => true,
      result: const {'externalId': 'fx_1'},
    );
    expect(reconciled.state, DurableJobState.succeeded);
    expect(reconciled.result, {'externalId': 'fx_1'});

    final job = enqueue(target, operation: 'idempotent');
    final first = target.claim(operation: 'idempotent')!;
    expect(target.beginRemote(first), job.id);
    expect(target.fail(first).state, DurableJobState.queued);
    expect(target.claim(operation: 'idempotent'), isNull);
    now = now.add(const Duration(milliseconds: 100));
    final retry = target.claim(operation: 'idempotent')!;
    expect(retry.job.attempts, 2);
    expect(target.beginRemote(retry), job.id);
    expect(target.completeRemote(retry).state, DurableJobState.succeeded);
    expect(
      () => target.completeRemote(first),
      throwsA(workError(DurableWorkErrorCode.leaseLost)),
    );
  });

  test('concurrent isolates apply each job exactly once', () async {
    final target = _workerQueue(databasePath)
      ..initialize()
      ..transaction((transaction) {
        transaction.database.execute(
          'CREATE TABLE effects (id TEXT PRIMARY KEY)',
        );
      });
    final expected = {
      for (var index = 0; index < 24; index++)
        enqueue(target, key: 'job-$index').id,
    };
    final workers = await Future.wait(
      List.generate(4, (_) => _runWorker(databasePath)),
    );
    final done = workers.expand((ids) => ids).toList();
    expect(done, unorderedEquals(expected));
    expect(target.claim(), isNull);
    final stored = target.transaction(
      (transaction) => transaction.database.select('SELECT id FROM effects'),
    );
    expect(stored.map((row) => row['id']), unorderedEquals(expected));
  });

  test('restarted periodic tasks enqueue once per UTC interval', () async {
    final target = queue();
    DurableScheduledTask task() => DurableScheduledTask.periodic(
      id: 'daily-report',
      interval: const Duration(minutes: 1),
      queue: target,
      tenantId: tenant,
      operation: 'record',
      version: 1,
      payload: payload,
      clock: () => now,
    );
    await task().run();
    now = now.add(const Duration(seconds: 10));
    await task().run();
    expect(target.claim(), isNotNull);
    expect(target.claim(), isNull);
    now = now.add(const Duration(minutes: 1));
    await task().run();
    expect(target.claim(), isNotNull);
  });

  test(
    'a future one-off task is stored before any scheduled timer can fire',
    () async {
      final target = queue();
      final future = now.add(const Duration(hours: 1));
      DurableScheduledTask task() => DurableScheduledTask.at(
        id: 'settle',
        scheduled: future,
        queue: target,
        tenantId: tenant,
        operation: 'record',
        version: 1,
        payload: payload,
      );
      final first = task();
      expect(first.isInstant, isTrue);
      await first.run();
      await task().run();
      expect(target.claim(), isNull);
      now = future;
      expect(target.claim()!.job.availableAt, future);
      expect(target.claim(), isNull);
    },
  );
}
