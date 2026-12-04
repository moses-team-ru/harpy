import 'dart:io';

import 'package:harpy/src/security/verified_principal.dart';
import 'package:harpy/src/work/durable_work.dart';
import 'package:test/test.dart';

void main() {
  const tenantId = 'tenant-a';
  const issuer = 'https://identity.example';
  const subject = 'agent-1';
  const operation = 'tickets.close';
  const original = {
    'id': 4,
    'changes': {'a': 1, 'b': 2},
  };
  final actor = VerifiedPrincipal(
    tenantId: tenantId,
    issuer: issuer,
    subject: subject,
    permissions: const {operation},
  );
  late Directory directory;
  late DateTime now;
  late bool livePermission;
  late bool remoteAction;
  late Map<String, ApprovedActionGrant> grants;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('harpy-approved-');
    now = DateTime.utc(2026);
    livePermission = true;
    remoteAction = false;
    grants = {};
  });
  tearDown(() => directory.deleteSync(recursive: true));

  ApprovedActionGrant approve(
    String id, {
    Map<String, Object?> input = original,
    Duration ttl = const Duration(minutes: 3),
    String tenant = tenantId,
  }) => grants[id] = ApprovedActionGrant(
    id: id,
    tenantId: tenant,
    issuer: issuer,
    subject: subject,
    action: operation,
    version: 1,
    inputDigest: ApprovedActionGrant.digest(input),
    expiresAt: now.add(ttl),
  );

  ({DurableWorkQueue queue, ApprovedActionExecutor executor}) start() {
    final definition = ApprovedActionDefinition(
      job: DurableJobDefinition(
        operation: operation,
        version: 1,
        retryDelay: Duration.zero,
        effect: remoteAction ? DurableEffect.remote : DurableEffect.local,
        validate: (payload) => payload['id'] is int,
      ),
      authorize: (principal, _) => principal.permissions.contains(operation),
    );
    final queue = DurableWorkQueue(
      databasePath: '${directory.path}/approvals.sqlite',
      definitions: [definition.queueDefinition],
      clock: () => now,
    )..initialize();
    final executor = ApprovedActionExecutor(
      queue: queue,
      actions: [definition],
      findApproval: (approvalId) async => grants[approvalId],
      verifyCaller: (issuer, subject, tenant) async =>
          livePermission &&
              issuer == actor.issuer &&
              subject == actor.subject &&
              tenant == actor.tenantId
          ? actor
          : null,
    );
    return (queue: queue, executor: executor);
  }

  Future<DurableJobSnapshot> submit(
    ApprovedActionExecutor executor, {
    Map<String, Object?> input = original,
    String grant = 'grant-1',
    String key = 'key-1',
    VerifiedPrincipal? principal,
    bool Function()? isCancelled,
  }) => executor.submit(
    principal: principal ?? actor,
    action: operation,
    input: input,
    approvalId: grant,
    idempotencyKey: key,
    isCancelled: isCancelled,
  );

  Matcher error(DurableWorkErrorCode code) => isA<DurableWorkException>()
      .having((failure) => failure.code, 'code', code);
  final denied = error(DurableWorkErrorCode.authorityDenied);

  test(
    'requires trusted exact input, active grant and the verified tenant',
    () async {
      final (:executor, :queue) = start();
      await expectLater(submit(executor), throwsA(denied));
      approve('grant-1', ttl: Duration.zero);
      await expectLater(submit(executor), throwsA(denied));
      approve('grant-1', tenant: 'tenant-b');
      await expectLater(submit(executor), throwsA(denied));
      approve('grant-1');
      await expectLater(
        submit(executor, input: const {'id': 999}),
        throwsA(denied),
      );
      expect(executor.claim(), isNull);
      expect(queue.claim(), isNull);
    },
  );

  test(
    'concurrent submissions dedupe and a grant cannot reserve another job',
    () async {
      final (:executor, :queue) = start();
      final peer = start().executor;
      approve('grant-1');
      expect(
        () => queue.enqueue(
          tenantId: tenantId,
          operation: operation,
          version: 1,
          payload: {
            'issuer': issuer,
            'subject': subject,
            'approvalId': 'grant-1',
            'input': original,
          },
        ),
        throwsA(denied),
      );
      final submitted = await Future.wait([submit(executor), submit(peer)]);
      final job = submitted.first;
      expect(submitted.last.id, job.id);
      expect(queue.claim(), isNull);
      await expectLater(submit(executor, key: 'key-2'), throwsA(denied));
      await expectLater(
        submit(executor, input: const {'id': 999}),
        throwsA(error(DurableWorkErrorCode.idempotencyConflict)),
      );

      final lease = executor.claim()!;
      expect(peer.claim(), isNull);
      expect(
        () => queue.completeLocal(lease, (_) => fail('authorization bypassed')),
        throwsA(denied),
      );
      final result = await executor.completeLocal(lease, (input, transaction) {
        expect(input, original);
        transaction.database.execute('CREATE TABLE tickets (id INTEGER)');
        transaction.database.execute('INSERT INTO tickets VALUES (?)', [
          input['id'],
        ]);
        return {'deleted': false, 'closed': true};
      });
      expect(result.state, DurableJobState.succeeded);
      grants.clear();
      final replay = await submit(
        executor,
        input: const {
          'changes': {'b': 2, 'a': 1},
          'id': 4,
        },
      );
      expect(replay.id, job.id);
      expect(replay.result, {'deleted': false, 'closed': true});
      livePermission = false;
      await expectLater(submit(executor), throwsA(denied));
      await expectLater(
        submit(executor, input: const {'id': 999}),
        throwsA(denied),
      );
    },
  );

  test(
    'worker rechecks live authority and requires a new grant after revocation',
    () async {
      final (:executor, :queue) = start();
      approve('grant-1');
      final job = await submit(executor);
      livePermission = false;
      final lease = executor.claim()!;
      await expectLater(
        executor.completeLocal(
          lease,
          (_, _) => fail('revoked caller executed'),
        ),
        throwsA(denied),
      );
      final parked = queue.read(tenantId: tenantId, id: job.id)!;
      expect(parked.state, DurableJobState.quarantined);
      expect(parked.reason, 'authorityDenied');
      livePermission = true;
      grants.remove('grant-1');
      approve('grant-2');
      final renewed = await executor.renewApproval(
        principal: actor,
        jobId: job.id,
        approvalId: 'grant-2',
      );
      expect(renewed.id, job.id);
      final retry = executor.claim()!;
      expect(
        (await executor.completeLocal(retry, (_, _) => null)).state,
        DurableJobState.succeeded,
      );
      expect(
        queue
            .audit(tenantId: tenantId, id: job.id)
            .map((event) => event.transition),
        ['renewedApproval', 'quarantined', 'approvedSubmission'],
      );
    },
  );

  test(
    'revocation during a remote dispatch preserves uncertain state',
    () async {
      remoteAction = true;
      final (:executor, :queue) = start();
      approve('grant-1');
      final job = await submit(executor);
      final lease = executor.claim()!;
      expect(await executor.beginRemote(lease), job.id);
      livePermission = false;
      await expectLater(executor.beginRemote(lease), throwsA(denied));
      expect(queue.fail(lease).state, DurableJobState.uncertain);
      expect(executor.claim(), isNull);
      expect(
        queue.unresolved(tenantId: tenantId).single.reason,
        'remoteUnconfirmed',
      );
    },
  );

  test(
    'cancelled admission reserves neither the grant nor its idempotency key',
    () async {
      final (:executor, :queue) = start();
      approve('grant-1');
      await expectLater(
        submit(executor, isCancelled: () => true),
        throwsA(error(DurableWorkErrorCode.submissionCancelled)),
      );
      expect(executor.claim(), isNull);
      expect(queue.claim(), isNull);
      final accepted = await submit(executor, key: 'after-cancellation');
      expect(accepted.state, DurableJobState.queued);
    },
  );
}
