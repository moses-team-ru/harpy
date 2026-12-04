import 'dart:convert';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

void main() {
  final principal = VerifiedPrincipal(
    issuer: 'https://issuer.example',
    subject: 'alice',
    tenantId: 'support',
  );
  late McpCallContext call;
  late int invocations;

  setUp(() {
    call = McpCallContext(principal);
    invocations = 0;
  });

  McpEntry register(OperationEffect effect) => mcpReadOperation(
    operation: ApplicationOperation<int, String>(
      id: 'ticket.read',
      version: 1,
      effect: effect,
      applyDefaults: true,
      input: OperationSchema({
        'ticket': OperationField(OperationFieldKind.integer, defaultValue: 1),
      }),
      output: OperationSchema({
        'summary': OperationField(OperationFieldKind.text, required: true),
      }),
      decode: (values) => values['ticket']! as int,
      execute: (context, ticket) {
        invocations++;
        expect(context.principal, same(principal));
        expect(context.correlationId, call.trace.traceId);
        if (ticket == 2) throw StateError('private persistence detail');
        return 'Ticket $ticket';
      },
      encode: (summary) => {'summary': summary},
    ),
    description: 'Read a ticket',
    scope: 'ticket:read',
    visibleTo: (principal) => principal.tenantId == 'support',
    permits: (principal, args) =>
        principal.tenantId == 'support' && (args['ticket']! as int) > 0,
  );

  test('MCP reads require an explicitly read-only operation', () {
    expect(() => register(OperationEffect.mutation), throwsArgumentError);
  });

  test(
    'MCP publishes schemas and applies input defaults before authorization',
    () async {
      final entry = register(OperationEffect.readOnly);

      expect(entry.definition['name'], 'ticket.read');
      expect(entry.definition['annotations'], {'readOnlyHint': true});
      expect(entry.definition['inputSchema'], containsPair('type', 'object'));
      expect(entry.definition['outputSchema'], containsPair('type', 'object'));
      expect(entry.visibleTo(principal), isTrue);
      expect(await entry.permits(principal, {}), isTrue);
      expect(await entry.permits(principal, {'ticket': 0}), isFalse);
      await expectLater(
        entry.permits(principal, {'ticket': 'one'}),
        throwsFormatException,
      );
      expect(await entry.invoke(call, {}), {
        'structuredContent': {'summary': 'Ticket 1'},
        'content': [
          {'type': 'text', 'text': '{"summary":"Ticket 1"}'},
        ],
        '_meta': {
          'dev.harpy/correlationId': call.trace.traceId,
          'dev.harpy/provenance': 'application-data',
        },
      });
      expect(invocations, 1);
    },
  );

  test(
    'MCP reports a correlated public failure without private details',
    () async {
      final entry = register(OperationEffect.readOnly);
      final outcome = await entry.invoke(call, {'ticket': 2});

      expect(outcome['isError'], isTrue);
      final encoded = jsonEncode(outcome);
      expect(encoded, contains('operation.failed'));
      expect(encoded, contains(call.trace.traceId));
      expect(encoded, isNot(contains('private persistence detail')));
      expect(invocations, 1);
    },
  );
}
