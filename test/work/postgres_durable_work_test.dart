import 'dart:io';
import 'dart:math';

import 'package:harpy/src/work/postgres_durable_work.dart';
import 'package:harpy/src/work/work_types.dart';
import 'package:postgres/postgres.dart' as pg;
import 'package:test/test.dart';

void main() {
  final dsn = Platform.environment['HARPY_TEST_POSTGRES_WORK_DSN'];
  const operation = 'fixture.apply';
  const remote = 'fixture.remote';
  const payload = {'count': 1};
  final definitions = [
    DurableJobDefinition(
      operation: operation,
      version: 1,
      retryDelay: Duration.zero,
      validate: (payload) => payload['count'] is int,
    ),
    DurableJobDefinition(
      operation: remote,
      version: 1,
      effect: DurableEffect.remote,
      retryDelay: Duration.zero,
      validate: (payload) => payload['count'] is int,
    ),
  ];
  late pg.Pool<void> pool;
  late String tenant;
  late PostgreSQLDurableWorkQueue queue;

  setUp(() async {
    pool = pg.Pool<void>.withUrl(dsn!);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    tenant = 'harpy-work-$stamp-${Random.secure().nextInt(1 << 20)}';
    queue = PostgreSQLDurableWorkQueue(pool: pool, definitions: definitions);
    await queue.initialize();
    await pool.execute('''
      CREATE TABLE IF NOT EXISTS _harpy_work_fixture_effects (
        tenant_id text NOT NULL,
        job_id text NOT NULL,
        PRIMARY KEY (tenant_id, job_id)
      )
      ''');
  });
  tearDown(() => pool.close());

  Future<DurableJobSnapshot> enqueue(String jobOperation, String key) =>
      queue.enqueue(
        tenantId: tenant,
        operation: jobOperation,
        version: 1,
        payload: payload,
        deduplicationKey: key,
      );

  Future<void> expire(PostgreSQLJobLease lease) async {
    await pool.execute(
      pg.Sql.named(
        'UPDATE _harpy_jobs SET lease_until = 1 WHERE id = @job:text',
      ),
      parameters: {'job': lease.job.id},
    );
  }

  Matcher error(DurableWorkErrorCode code) => isA<DurableWorkException>()
      .having((failure) => failure.code, 'code', code);

  group(
    'shared PostgreSQL queue',
    () {
      test(
        'competing workers and enqueues apply each durable job once',
        () async {
          final repeated = await Future.wait(
            List.generate(8, (_) => enqueue(operation, 'shared')),
          );
          expect(repeated.map((job) => job.id).toSet(), hasLength(1));
          final jobs = await Future.wait(
            List.generate(16, (index) => enqueue(operation, 'pending-$index')),
          );
          final expected = {repeated.first.id, ...jobs.map((job) => job.id)};
          Future<List<String>> work() async {
            final done = <String>[];
            while (true) {
              final lease = await queue.claim(tenantId: tenant);
              if (lease == null) break;
              final result = await queue.completeLocal(lease, (
                transaction,
              ) async {
                await transaction.session.execute(
                  pg.Sql.named('''
                INSERT INTO _harpy_work_fixture_effects (tenant_id, job_id)
                VALUES (@tenant:text, @job:text)
                '''),
                  parameters: {'tenant': tenant, 'job': lease.job.id},
                );
                return {'applied': true};
              });
              expect(result.state, DurableJobState.succeeded);
              done.add(result.id);
            }
            return done;
          }

          final done = await Future.wait(List.generate(5, (_) => work()));
          expect(
            done.where((result) => result.isNotEmpty),
            hasLength(greaterThan(1)),
          );
          expect(done.expand((worker) => worker), unorderedEquals(expected));
          expect((await enqueue(operation, 'shared')).result, {
            'applied': true,
          });
          expect(
            await queue.read(tenantId: 'other', id: repeated.first.id),
            isNull,
          );
        },
      );

      test(
        'expired lease fences completion and rolls back an outbox insert',
        () async {
          final job = await enqueue(operation, 'original');
          final first = (await queue.claim(
            operation: operation,
            tenantId: tenant,
          ))!;
          await expire(first);
          final second = (await queue.claim(
            operation: operation,
            tenantId: tenant,
          ))!;
          expect(second.job.id, first.job.id);
          expect(second.job.attempts, 2);
          await expectLater(
            queue.completeLocal(first, (_) async => fail('stale worker acted')),
            throwsA(error(DurableWorkErrorCode.leaseLost)),
          );
          Future<Map<String, Object?>> effect(
            PostgreSQLWorkTransaction transaction, {
            bool rollback = false,
          }) async {
            await transaction.enqueue(
              tenantId: tenant,
              operation: remote,
              version: 1,
              payload: payload,
              deduplicationKey: job.id,
            );
            if (rollback) throw StateError('fixture rollback');
            return {'queued': true};
          }

          await expectLater(
            queue.completeLocal(
              second,
              (transaction) => effect(transaction, rollback: true),
            ),
            throwsStateError,
          );
          expect(
            await queue.claim(operation: remote, tenantId: tenant),
            isNull,
          );
          expect((await queue.completeLocal(second, effect)).result, {
            'queued': true,
          });
          final started = (await queue.claim(
            operation: remote,
            tenantId: tenant,
          ))!;
          expect(await queue.beginRemote(started), started.job.id);
          await expire(started);
          expect(
            await queue.claim(operation: remote, tenantId: tenant),
            isNull,
          );
          expect(
            (await queue.unresolved(tenantId: tenant)).single.state,
            DurableJobState.uncertain,
          );
          final settled = await queue.reconcile(
            tenantId: tenant,
            id: started.job.id,
            decision: const DurableRecoveryDecision(
              actor: 'operator',
              reason: 'PG-1',
            ),
            reconciliation: DurableReconciliation.absent,
            authorize: (_, _) => true,
          );
          expect(settled.state, DurableJobState.queued);
          expect(
            (await queue.audit(
              tenantId: tenant,
              id: settled.id,
            )).first.transition,
            'reconciled.absent',
          );
        },
      );
    },
    skip: dsn == null
        ? 'Set HARPY_TEST_POSTGRES_WORK_DSN to a dedicated test database.'
        : null,
  );
}
