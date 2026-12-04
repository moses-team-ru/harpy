import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:harpy/src/mcp/mcp_authorization.dart';
import 'package:harpy/src/mcp/mcp_registry.dart';
import 'package:harpy/src/observability/http_tracing.dart';
import 'package:harpy/src/security/unique_json.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart';

/// MCP audit metadata. Arguments, result bodies, and credentials are omitted.
typedef McpAuditEvent = ({
  String operation,
  String outcome,
  String traceId,
  String spanId,
  Duration elapsed,
});

/// Stateless MCP 2026-07-28 over Shelf, with immutable reviewed registrations.
final class McpServer {
  /// Configures the endpoint, OAuth discovery and execution limits.
  McpServer({
    required this.authorization,
    required Iterable<McpEntry> entries,
    required this.name,
    required this.version,
    Set<String> allowedOrigins = const {},
    this.maxRequestBytes = 64 * 1024,
    this.maxResultBytes = 256 * 1024,
    this.maxConcurrent = 8,
    this.deadline = const Duration(seconds: 15),
    this.onAudit,
  }) : allowedOrigins = Set.unmodifiable(allowedOrigins) {
    if (name.trim().isEmpty ||
        version.trim().isEmpty ||
        maxRequestBytes < 1024 ||
        maxResultBytes < 1024 ||
        maxConcurrent < 1 ||
        deadline <= Duration.zero) {
      throw ArgumentError('Invalid MCP server metadata or limits.');
    }
    for (final origin in allowedOrigins) {
      final uri = Uri.tryParse(origin);
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.origin != origin) {
        throw ArgumentError(
          'MCP origins must be explicitly configured origins.',
        );
      }
    }
    for (final entry in entries) {
      if (_entries[entry.kind]!.containsKey(entry.identifier) ||
          !authorization.scopes.contains(entry.scope)) {
        throw ArgumentError('Duplicate MCP identifier or undeclared scope.');
      }
      _entries[entry.kind]![entry.identifier] = entry;
    }
  }

  /// Protocol revision served by this endpoint.
  static const protocolVersion = '2026-07-28';
  static const _protocolKey = 'io.modelcontextprotocol/protocolVersion';
  static const _noCache = {'ttlMs': 0, 'cacheScope': 'private'};
  static final _bearer = RegExp(
    r'^Bearer ([A-Za-z0-9._~+/\-]+=*)$',
    caseSensitive: false,
  );

  /// Protected resource authentication policy.
  final McpAuthorization authorization;

  /// Public server name.
  final String name;

  /// Public server software version.
  final String version;

  /// Origins accepted when an Origin header is supplied.
  final Set<String> allowedOrigins;

  /// Maximum encoded JSON request bytes.
  final int maxRequestBytes;

  /// Maximum encoded success response bytes.
  final int maxResultBytes;

  /// Maximum requests occupying authentication or service capacity.
  final int maxConcurrent;

  /// Deadline for service work or receiving the JSON request body.
  final Duration deadline;

  /// Optional sink for payload-free operation evidence.
  final FutureOr<void> Function(McpAuditEvent)? onAudit;

  final _entries = {
    for (final kind in McpKind.values) kind: <String, McpEntry>{},
  };
  int _active = 0;

  /// Mounts both endpoints and leaves unrelated Shelf routes untouched.
  Middleware middleware() =>
      (next) => (request) {
        final path = request.requestedUri.path;
        return _matches(path) ? handle(request) : next(request);
      };

  bool _matches(String path) =>
      path == authorization.resource.path ||
      path == authorization.metadataUri.path;

  /// Routes the MCP endpoint and its protected resource metadata document.
  ///
  /// Serve behind TLS at the configured canonical resource URI.
  Future<Response> handle(Request request) async {
    final path = request.requestedUri.path;
    if (!_matches(path)) {
      return Response.notFound('');
    }
    final origin = request.headers['origin'];
    if (origin != null && !allowedOrigins.contains(origin)) {
      return Response.forbidden('');
    }
    if (path == authorization.metadataUri.path) {
      return request.method == 'GET'
          ? _json(200, jsonEncode(authorization.metadata))
          : Response(405, headers: {'allow': 'GET'});
    }
    if (request.method != 'POST') {
      return Response(405, headers: {'allow': 'POST'});
    }
    final auth = request.headers['authorization'];
    final credential = auth == null ? null : _bearer.firstMatch(auth)?.group(1);
    if (credential == null || credential.length > 16384) {
      return _unauthorized(invalid: auth != null);
    }
    // Reserve before reading or authenticating the request. Reserve execution
    // capacity until the service completes, including after a timeout.
    if (_active >= maxConcurrent) return Response(503);
    _active++;
    var handedOff = false;
    try {
      VerifiedPrincipal? principal;
      final verification = authorization.authenticate(credential);
      try {
        principal = await verification.timeout(deadline);
      } on TimeoutException {
        handedOff = true;
        verification.whenComplete(() => _active--).ignore();
        return Response(503);
      } on Object {
        return Response(503);
      }
      if (principal == null) return _unauthorized(invalid: true);
      final length = request.contentLength;
      if (length != null && length > maxRequestBytes) return Response(413);
      if (!_accepts(request, 'application/json') ||
          !_accepts(request, 'text/event-stream')) {
        return Response(406);
      }
      if (request.mimeType != 'application/json') return Response(415);
      Map<String, Object?>? message;
      try {
        final source = await _readBody(request);
        if (source == null) return Response(413);
        requireUniqueJsonKeys(source);
        final decoded = jsonDecode(source);
        if (decoded is Map<String, Object?>) message = decoded;
      } on FormatException {
        return _error(400, null, -32700, 'Parse error');
      } on TimeoutException {
        return Response(408);
      }
      final rawId = message?['id'];
      final id = switch (rawId) {
        final int value => value,
        final String value when value.length <= 256 => value,
        _ => null,
      };
      final method = message?['method'];
      if (message?['jsonrpc'] != '2.0' || id == null || method is! String) {
        return _error(400, null, -32600, 'Invalid request');
      }
      final rawParams = message?['params'];
      if (rawParams is! Map<String, Object?>) {
        return _error(400, id, -32602, 'Invalid parameters');
      }
      final meta = rawParams['_meta'];
      final protocol = request.headers['mcp-protocol-version'];
      if (meta is! Map<String, Object?> ||
          protocol == null ||
          meta[_protocolKey] != protocol ||
          request.headers['mcp-method'] != method) {
        return _error(400, id, -32020, 'Header mismatch');
      }
      if (protocol != protocolVersion) {
        return _error(400, id, -32022, 'Unsupported protocol version', {
          'supported': [protocolVersion],
          'requested': protocol,
        });
      }
      if (meta['io.modelcontextprotocol/clientCapabilities']
          is! Map<String, Object?>) {
        return _error(400, id, -32602, 'Client capabilities are required');
      }
      if (method == 'server/discover') {
        return _result(id, {
          'supportedVersions': [protocolVersion],
          'capabilities': {
            for (final kind in McpKind.values)
              if (_entries[kind]!.isNotEmpty) kind.listKey: <String, Object?>{},
          },
        });
      }
      if (method == 'resources/templates/list' &&
          _entries[McpKind.resource]!.isNotEmpty) {
        return _result(id, {'resourceTemplates': <Object?>[], ..._noCache});
      }
      for (final kind in McpKind.values) {
        final registered = _entries[kind]!;
        if (registered.isEmpty) continue;
        if (method == kind.listMethod) {
          return _result(id, {
            ..._noCache,
            kind.listKey: [
              for (final entry in registered.values)
                if (principal.scopes.contains(entry.scope) &&
                    entry.visibleTo(principal))
                  entry.definition,
            ],
          });
        }
        if (method != kind.callMethod) continue;

        final identifier = rawParams[kind.key];
        if (identifier is! String ||
            identifier != _headerName(request.headers['mcp-name'])) {
          return _error(400, id, -32020, 'Header mismatch');
        }
        final entry = registered[identifier];
        if (entry == null || !entry.visibleTo(principal)) {
          return _error(200, id, -32602, 'Unknown entry');
        }
        if (!principal.scopes.contains(entry.scope)) {
          return Response(
            403,
            headers: {
              'cache-control': 'no-store',
              'www-authenticate': authorization.challenge(
                error: 'insufficient_scope',
                scope: entry.scope,
              ),
            },
          );
        }
        final args = rawParams['arguments'];
        if (args != null && args is! Map<String, Object?>) {
          return _error(200, id, -32602, 'Invalid arguments');
        }
        final arguments = args is Map<String, Object?>
            ? args
            : <String, Object?>{};
        final token = meta['progressToken'];
        if (token != null &&
            (token is String ? token.length > 128 : token is! int)) {
          return _error(200, id, -32602, 'Invalid progress token');
        }
        final trace = HarpyTraceContext.of(request)?.child();
        if (token != null) {
          final response = _stream(
            id,
            token,
            entry,
            principal,
            arguments,
            trace,
          );
          handedOff = true;
          return response;
        }
        final context = McpCallContext(principal, trace: trace);
        final result = _execute(id, entry, context, arguments);
        handedOff = true;
        return _json(
          200,
          await result.timeout(
            deadline,
            onTimeout: () {
              context.cancel();
              return _rpcError(id, 1001, 'Operation timed out');
            },
          ),
        );
      }
      return _error(404, id, -32601, 'Method not found');
    } on Object {
      return _error(500, null, -32603, 'Internal error');
    } finally {
      if (!handedOff) _active--;
    }
  }

  Future<String> _execute(
    Object id,
    McpEntry entry,
    McpCallContext context,
    Map<String, Object?> arguments,
  ) async {
    final clock = Stopwatch()..start();
    var outcome = 'failed';
    try {
      if (!await entry.permits(context.principal, arguments)) {
        outcome = 'denied';
        return _rpcError(id, -32602, 'Unknown entry');
      }
      if (context.cancelled) return _rpcError(id, 1002, 'Cancelled');
      final value = await entry.invoke(context, arguments);
      final message = _boundedResult(id, {
        ...value,
        if (entry.kind != McpKind.tool) ..._noCache,
      });
      outcome = switch (message) {
        null => 'result_limit',
        _ when value['isError'] == true => 'tool_error',
        _ => 'completed',
      };
      return message ?? _rpcError(id, 1003, 'Result exceeds limits');
    } on FormatException {
      outcome = 'invalid_input';
      return _rpcError(id, -32602, 'Invalid arguments');
    } on Object {
      return _rpcError(id, -32603, 'Internal error');
    } finally {
      _active--;
      if (onAudit case final sink?) {
        Future<void>.sync(
          () => sink((
            operation: entry.identifier,
            outcome: context.cancelled ? 'cancelled' : outcome,
            traceId: context.trace.traceId,
            spanId: context.trace.spanId,
            elapsed: clock.elapsed,
          )),
        ).ignore();
      }
    }
  }

  Response _stream(
    Object id,
    Object token,
    McpEntry entry,
    VerifiedPrincipal principal,
    Map<String, Object?> arguments,
    HarpyTraceContext? trace,
  ) {
    late final StreamController<List<int>> controller;
    var previous = -1;
    var count = 0;
    void send(String data) {
      if (!controller.isClosed) {
        controller.add(utf8.encode('event: message\ndata: $data\n\n'));
      }
    }

    final context = McpCallContext(
      principal,
      trace: trace,
      onProgress: (current, total) {
        if (count >= 64 ||
            current <= previous ||
            (total != null && total < current)) {
          return;
        }
        previous = current;
        count++;
        send(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'notifications/progress',
            'params': {
              'progressToken': token,
              'progress': current,
              if (total != null) 'total': total,
            },
          }),
        );
      },
    );
    controller = StreamController<List<int>>(onCancel: context.cancel);
    final execution = _execute(id, entry, context, arguments);
    unawaited(
      execution
          .timeout(
            deadline,
            onTimeout: () {
              context.cancel();
              return _rpcError(id, 1001, 'Operation timed out');
            },
          )
          .then((message) async {
            // Buffer the terminal result even when the HTTP adapter subscribes later.
            if (!controller.isClosed) {
              controller.add(utf8.encode('event: message\ndata: $message\n\n'));
              await controller.close();
            }
          }),
    );
    return Response.ok(
      controller.stream,
      headers: {
        'content-type': 'text/event-stream',
        'cache-control': 'no-store',
      },
    );
  }

  Future<String?> _readBody(Request request) async {
    final stream = StreamIterator(request.read());
    final builder = BytesBuilder(copy: false);
    final clock = Stopwatch()..start();
    try {
      while (await stream.moveNext().timeout(deadline - clock.elapsed)) {
        final bytes = stream.current;
        if (bytes.length > maxRequestBytes - builder.length) return null;
        builder.add(bytes);
      }
      return utf8.decode(builder.takeBytes());
    } finally {
      await stream.cancel();
    }
  }

  bool _accepts(Request request, String expected) {
    final accept = request.headers['accept'] ?? '';
    return accept.split(',').any((value) {
      final parts = value.split(';');
      return parts.first.trim().toLowerCase() == expected &&
          !parts.skip(1).any((part) {
            final parameter = part.trim().toLowerCase();
            if (!parameter.startsWith('q=')) return false;
            return (double.tryParse(parameter.substring(2)) ?? 0) <= 0;
          });
    });
  }

  String? _headerName(String? value) {
    const prefix = '=?base64?';
    const suffix = '?=';
    if (value == null || value.length > 4096) return null;
    if (!value.startsWith(prefix) || !value.endsWith(suffix)) return value;
    try {
      return utf8.decode(
        base64.decode(
          value.substring(prefix.length, value.length - suffix.length),
        ),
      );
    } on FormatException {
      return null;
    }
  }

  Response _unauthorized({required bool invalid}) => Response(
    401,
    headers: {
      'cache-control': 'no-store',
      'www-authenticate': authorization.challenge(
        error: invalid ? 'invalid_token' : null,
      ),
    },
  );

  String? _boundedResult(Object id, Map<String, Object?> result) {
    final declaredMetadata = result['_meta'];
    final message = jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'result': {
        ...result,
        'resultType': 'complete',
        '_meta': {
          if (declaredMetadata is Map<String, Object?>) ...declaredMetadata,
          'io.modelcontextprotocol/serverInfo': {
            'name': name,
            'version': version,
          },
        },
      },
    });
    return utf8.encode(message).length <= maxResultBytes ? message : null;
  }

  Response _result(Object id, Map<String, Object?> result) => _json(
    200,
    _boundedResult(id, result) ?? _rpcError(id, 1003, 'Result exceeds limits'),
  );

  static String _rpcError(
    Object? id,
    int code,
    String message, [
    Map<String, Object?>? data,
  ]) => jsonEncode({
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message, if (data != null) 'data': data},
  });

  static Response _error(
    int status,
    Object? id,
    int code,
    String message, [
    Map<String, Object?>? data,
  ]) => _json(status, _rpcError(id, code, message, data));

  static Response _json(int status, String body) => Response(
    status,
    body: body,
    headers: {'content-type': 'application/json', 'cache-control': 'no-store'},
  );
}
