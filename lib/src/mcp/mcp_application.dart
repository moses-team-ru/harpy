import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/mcp/mcp_registry.dart';
import 'package:harpy/src/security/verified_principal.dart';

/// Exposes a reviewed, read-only application operation through MCP.
McpEntry mcpReadOperation<I, O>({
  required ApplicationOperation<I, O> operation,
  required String description,
  required String scope,
  required bool Function(VerifiedPrincipal) visibleTo,
  required FutureOr<bool> Function(VerifiedPrincipal, Map<String, Object?>)
  permits,
}) {
  if (!operation.readOnly) {
    throw ArgumentError(
      'An application operation exposed for MCP reads must declare a read-only effect.',
    );
  }
  return McpEntry(
    kind: McpKind.tool,
    identifier: operation.id,
    scope: scope,
    definition: {
      'description': description,
      'inputSchema': operation.input.toJsonSchema(standalone: true),
      'outputSchema': operation.output.toJsonSchema(standalone: true),
      'annotations': {'readOnlyHint': true},
    },
    visibleTo: visibleTo,
    permits: (principal, values) async {
      try {
        return await permits(
          principal,
          operation.input.validate(
            values,
            applyDefaults: operation.applyDefaults,
          ),
        );
      } on OperationProblem {
        throw const FormatException('Invalid operation arguments');
      }
    },
    invoke: (context, arguments) async {
      final correlation = context.trace.traceId;
      try {
        final output = await operation.invoke(
          arguments,
          principal: context.principal,
          correlationId: correlation,
        );
        return {
          'structuredContent': output,
          'content': [
            {'type': 'text', 'text': jsonEncode(output)},
          ],
          '_meta': {
            'dev.harpy/correlationId': correlation,
            'dev.harpy/provenance': 'application-data',
          },
        };
      } on OperationProblem catch (problem) {
        return {
          'isError': true,
          'content': [
            {'type': 'text', 'text': jsonEncode(problem.toJson(correlation))},
          ],
        };
      }
    },
  );
}
