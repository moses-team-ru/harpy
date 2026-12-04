import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/mcp/mcp_registry.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:harpy/src/work/durable_work.dart';

/// Registers durable submission for an explicitly enabled approved action.
///
/// The worker independently checks current policy and the bound approval
/// before performing the effect. This MCP call reports a durable job record.
McpEntry mcpApprovedAction({
  required ApprovedActionExecutor executor,
  required String action,
  required String scope,
  required String description,
  required OperationSchema input,
  required bool Function(VerifiedPrincipal) visibleTo,
  required FutureOr<bool> Function(VerifiedPrincipal, Map<String, Object?>)
  permits,
}) => McpEntry(
  kind: McpKind.tool,
  identifier: action,
  scope: scope,
  definition: {
    'description': description,
    'inputSchema': {
      'type': 'object',
      'properties': {
        'input': input.toJsonSchema(),
        'approvalId': {'type': 'string'},
        'idempotencyKey': {'type': 'string'},
      },
      'required': ['input', 'approvalId', 'idempotencyKey'],
      'additionalProperties': false,
    },
    'annotations': {'readOnlyHint': false, 'idempotentHint': true},
  },
  visibleTo: visibleTo,
  permits: (principal, arguments) async {
    final payload = arguments['input'];
    if (payload is! Map<String, Object?>) return false;
    try {
      return await permits(principal, input.validate(payload));
    } on OperationProblem {
      return false;
    }
  },
  invoke: (context, arguments) async {
    final payload = arguments['input'];
    final approvalId = arguments['approvalId'];
    final key = arguments['idempotencyKey'];
    if (payload is! Map<String, Object?> ||
        approvalId is! String ||
        key is! String ||
        arguments.length != 3 ||
        context.cancelled) {
      throw const FormatException('Invalid approved action submission');
    }
    try {
      final normalized = input.validate(payload);
      final job = await executor.submit(
        principal: context.principal,
        action: action,
        input: normalized,
        approvalId: approvalId,
        idempotencyKey: key,
        isCancelled: () => context.cancelled,
      );
      final receipt = {'id': job.id, 'state': job.state.name};
      return {
        'content': [
          {'type': 'text', 'text': jsonEncode(receipt)},
        ],
        'structuredContent': receipt,
      };
    } on OperationProblem {
      return _rejected('invalid_input');
    } on DurableWorkException catch (error) {
      return _rejected(error.code.name);
    }
  },
);

Map<String, Object?> _rejected(String code) => {
  'isError': true,
  'content': [
    {
      'type': 'text',
      'text': jsonEncode({'code': code}),
    },
  ],
};
