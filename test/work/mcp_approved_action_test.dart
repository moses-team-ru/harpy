import 'dart:async';
import 'dart:io';

import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/mcp/mcp_approved_action.dart';
import 'package:harpy/src/mcp/mcp_registry.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:harpy/src/work/durable_work.dart';
import 'package:test/test.dart';

void main() {
  const operation = 'ticket.close';
  const principalIssuer = 'https://issuer.example';
  const tenantId = 'integration-fixture';
  const subject = 'subject-1';
  final principal = VerifiedPrincipal(
    issuer: principalIssuer,
    tenantId: tenantId,
    subject: subject,
    permissions: const {operation},
    scopes: const {'tickets:close'},
  );
  final input = OperationSchema({
    'ticket': OperationField(
      OperationFieldKind.text,
      trim: true,
      required: true,
    ),
  });
  const arguments = <String, Object?>{
    'input': {'ticket': '  T-1  '},
    'idempotencyKey': 'same-key',
    'approvalId': 'grant',
  };
  late Directory directory;
  late ApprovedActionExecutor executor;
  late McpEntry tool;
  late Completer<void> grantLookupStarted;
  late Completer<void> grantLookupContinue;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('harpy-mcp-approval-');
    grantLookupStarted = Completer<void>();
    grantLookupContinue = Completer<void>();
    final now = DateTime.utc(2026);
    final action = ApprovedActionDefinition(
      job: DurableJobDefinition(
        operation: operation,
        version: 1,
        validate: (payload) => payload['ticket'] == 'T-1',
      ),
      authorize: (caller, payload) =>
          caller.permissions.contains(operation) && payload['ticket'] == 'T-1',
    );
    final queue = DurableWorkQueue(
      databasePath: '${directory.path}/approval.sqlite',
      definitions: [action.queueDefinition],
      clock: () => now,
    )..initialize();
    executor = ApprovedActionExecutor(
      queue: queue,
      actions: [action],
      verifyCaller: (_, _, _) => principal,
      findApproval: (id) async {
        if (!grantLookupStarted.isCompleted) grantLookupStarted.complete();
        await grantLookupContinue.future;
        return ApprovedActionGrant(
          id: id,
          issuer: principalIssuer,
          subject: subject,
          tenantId: tenantId,
          action: operation,
          version: 1,
          inputDigest: ApprovedActionGrant.digest(const {'ticket': 'T-1'}),
          expiresAt: now.add(const Duration(minutes: 1)),
        );
      },
    );
    tool = mcpApprovedAction(
      executor: executor,
      action: operation,
      scope: 'tickets:close',
      description: 'Queue the approved ticket close.',
      input: input,
      visibleTo: (caller) => caller.permissions.contains(operation),
      permits: (_, payload) => payload['ticket'] == 'T-1',
    );
  });

  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'MCP policy, approval and worker use the same normalized input',
    () async {
      expect(await tool.permits(principal, arguments), isTrue);
      grantLookupContinue.complete();
      final result = await tool.invoke(McpCallContext(principal), arguments);
      final output = result['structuredContent']! as Map<String, Object?>;
      expect(output['state'], DurableJobState.queued.name);
      final claimed = executor.claim()!;
      expect(output['id'], claimed.job.id);
      await executor.completeLocal(claimed, (payload, _) {
        expect(payload, {'ticket': 'T-1'});
        return null;
      });
    },
  );

  test(
    'MCP cancellation during approval lookup leaves no durable effect',
    () async {
      final context = McpCallContext(principal);
      final call = tool.invoke(context, arguments);
      await grantLookupStarted.future.timeout(const Duration(seconds: 5));
      context.cancel();
      grantLookupContinue.complete();
      final result = await call;
      expect(result['isError'], isTrue);
      expect(executor.claim(), isNull);

      final retried = await tool.invoke(McpCallContext(principal), arguments);
      final output = retried['structuredContent']! as Map<String, Object?>;
      expect(output['state'], DurableJobState.queued.name);
    },
  );
}
