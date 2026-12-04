import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/observability/http_tracing.dart';
import 'package:harpy/src/security/verified_principal.dart';

/// Discovery and dispatch for an explicitly registered MCP capability.
enum McpKind {
  /// Callable application operation.
  tool('tools/list', 'tools/call', 'tools', 'name'),

  /// Readable application data.
  resource('resources/list', 'resources/read', 'resources', 'uri'),

  /// Reviewed prompt template.
  prompt('prompts/list', 'prompts/get', 'prompts', 'name');

  const McpKind(this.listMethod, this.callMethod, this.listKey, this.key);

  /// RPC method for discovery.
  final String listMethod;

  /// RPC method for accessing the capability.
  final String callMethod;

  /// Response property containing discovered entries.
  final String listKey;

  /// Request and declaration property carrying the identifier.
  final String key;
}

/// Per-request identity and cooperative cancellation for registered operations.
final class McpCallContext {
  /// Creates a call context controlled by the transport.
  McpCallContext(
    this.principal, {
    HarpyTraceContext? trace,
    void Function(int, int?)? onProgress,
  }) : trace = trace ?? HarpyTraceContext.root(),
       _onProgress = onProgress;

  /// Authenticated application principal for this call.
  final VerifiedPrincipal principal;

  /// Trace context for correlating protocol and application diagnostics.
  final HarpyTraceContext trace;
  final void Function(int, int?)? _onProgress;
  bool _cancelled = false;

  /// Whether the transport has signalled cancellation.
  bool get cancelled => _cancelled;

  /// Signals cancellation without releasing the executor slot.
  void cancel() => _cancelled = true;

  /// Publishes a numeric operation milestone on transports that support it.
  void progress(int current, {int? total}) {
    if (!_cancelled) _onProgress?.call(current, total);
  }
}

/// One reviewed discovery entry and service binding.
final class McpEntry {
  /// Registers a bounded capability with operation-specific access policy.
  McpEntry({
    required this.kind,
    required this.identifier,
    required this.scope,
    required Map<String, Object?> definition,
    required this.visibleTo,
    required this.permits,
    required this.invoke,
  }) : _definition = jsonEncode({...definition, kind.key: identifier}) {
    final schema = definition['inputSchema'];
    if (identifier.trim().isEmpty ||
        identifier.length > 512 ||
        !RegExp(r'^[\x21\x23-\x5B\x5D-\x7E]+$').hasMatch(scope) ||
        definition['description'] is! String ||
        (kind == McpKind.tool &&
            (schema is! Map || schema['type'] != 'object'))) {
      throw ArgumentError('Invalid MCP registration.');
    }
    if (_definition.length > 16384) {
      throw ArgumentError('MCP definition exceeds registration limit.');
    }
    if (kind == McpKind.tool && _definition.contains('"x-mcp-header":')) {
      throw ArgumentError(
        'MCP custom parameter header bindings are unsupported.',
      );
    }
  }

  /// Capability family.
  final McpKind kind;

  /// Stable reviewed identifier.
  final String identifier;

  /// OAuth scope required to discover or invoke this entry.
  final String scope;
  final String _definition;

  /// Determines which principals may discover this entry.
  final bool Function(VerifiedPrincipal) visibleTo;

  /// Checks the current object policy for this invocation.
  final FutureOr<bool> Function(VerifiedPrincipal, Map<String, Object?>)
  permits;

  /// Runs the registered service and returns its protocol result.
  final FutureOr<Map<String, Object?>> Function(
    McpCallContext,
    Map<String, Object?>,
  )
  invoke;

  /// Returns a detached copy of the reviewed definition.
  Map<String, Object?> get definition =>
      (jsonDecode(_definition) as Map).cast<String, Object?>();
}
