import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/mcp/mcp_authorization.dart';
import 'package:harpy/src/mcp/mcp_registry.dart';
import 'package:harpy/src/mcp/mcp_server.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

final _resource = Uri.parse('https://api.example.test/mcp');
final _issuer = Uri.parse('https://identity.example.test');
final _now = DateTime.utc(2026, 11);

McpAuthorization _authorization() => McpAuthorization(
  resource: _resource,
  issuer: _issuer,
  scopes: const {'tickets:read'},
  clock: () => _now,
  verifyToken: (credential) => McpAccessToken(
    issuer: _issuer,
    subject: credential == 'private' ? 'bob' : 'alice',
    audiences: {
      if (credential == 'other-audience') 'other' else _resource.toString(),
    },
    scopes: {if (credential != 'no-scope') 'tickets:read'},
    expiresAt: credential == 'expired'
        ? _now
        : _now.add(const Duration(minutes: 1)),
  ),
  resolvePrincipal: (token) => VerifiedPrincipal(
    subject: token.subject,
    tenantId: token.subject == 'alice' ? 'tenant-one' : 'tenant-two',
    issuer: token.issuer.toString(),
    scopes: token.scopes,
  ),
);

McpEntry _entry({
  FutureOr<Map<String, Object?>> Function(McpCallContext)? invoke,
  Map<String, Object?>? definition,
}) => McpEntry(
  kind: McpKind.tool,
  identifier: 'read_ticket',
  scope: 'tickets:read',
  definition:
      definition ??
      {
        'description': 'Read a ticket',
        'inputSchema': {'type': 'object'},
      },
  visibleTo: (principal) => principal.tenantId == 'tenant-one',
  permits: (_, arguments) => arguments['id'] == 'T1',
  invoke: (context, _) =>
      invoke?.call(context) ??
      {
        'structuredContent': {'id': 'T1'},
      },
);

Request _rpc(
  String method, {
  String? credential = 'valid',
  String? name,
  String? headerMethod,
  String? origin,
  Object? progress,
  Map<String, Object?>? arguments,
}) => Request(
  'POST',
  _resource,
  headers: {
    'content-type': 'application/json',
    'accept': 'application/json, text/event-stream',
    'mcp-protocol-version': McpServer.protocolVersion,
    'mcp-method': headerMethod ?? method,
    if (name != null) 'mcp-name': name,
    if (origin != null) 'origin': origin,
    if (credential != null) 'authorization': 'Bearer $credential',
  },
  body: jsonEncode({
    'jsonrpc': '2.0',
    'id': 1,
    'method': method,
    'params': {
      if (name != null) 'name': name,
      if (arguments != null) 'arguments': arguments,
      '_meta': {
        'io.modelcontextprotocol/protocolVersion': McpServer.protocolVersion,
        'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
        if (progress != null) 'progressToken': progress,
      },
    },
  }),
);

Future<dynamic> _body(Response response) async =>
    jsonDecode(await response.readAsString());

void main() {
  test(
    'discovery publishes protected metadata and checks bearer validity',
    () async {
      final server = McpServer(
        name: 'Harpy',
        version: 'fixture',
        authorization: _authorization(),
        entries: [_entry()],
      );
      final unauthorized = await server.handle(
        _rpc('server/discover', credential: null),
      );
      expect(unauthorized.statusCode, 401);
      expect(
        unauthorized.headers['www-authenticate'],
        contains('/.well-known/oauth-protected-resource/mcp'),
      );
      final metadata = await server.handle(
        Request('GET', server.authorization.metadataUri),
      );
      expect((await _body(metadata))['authorization_servers'], [
        _issuer.toString(),
      ]);
      for (final credential in ['other-audience', 'expired']) {
        final refused = await server.handle(
          _rpc('tools/list', credential: credential),
        );
        expect(refused.statusCode, 401);
        expect(refused.headers['www-authenticate'], contains('invalid_token'));
      }
      final crossOrigin = await server.handle(
        _rpc('tools/list', origin: 'https://unknown.test'),
      );
      expect(crossOrigin.statusCode, 403);
    },
  );

  test(
    'binding, visibility, scope and object policy are independent',
    () async {
      final definition = <String, Object?>{
        'description': 'Read a ticket',
        'inputSchema': {'type': 'object'},
      };
      final server = McpServer(
        name: 'Harpy',
        version: 'fixture',
        authorization: _authorization(),
        entries: [_entry(definition: definition)],
      );
      definition['description'] = 'Changed outside registration';
      final mismatch = await server.handle(
        _rpc('tools/list', headerMethod: 'tools/call'),
      );
      expect(mismatch.statusCode, 400);
      expect((await _body(mismatch))['error']['code'], -32020);
      final list = await _body(await server.handle(_rpc('tools/list')));
      expect(
        (list['result']['tools'] as List).single['description'],
        'Read a ticket',
      );
      final hidden = await _body(
        await server.handle(_rpc('tools/list', credential: 'private')),
      );
      expect(hidden['result']['tools'], isEmpty);
      final scope = await server.handle(
        _rpc('tools/call', name: 'read_ticket', credential: 'no-scope'),
      );
      expect(scope.statusCode, 403);
      expect(scope.headers['www-authenticate'], contains('insufficient_scope'));
      final denied = await _body(
        await server.handle(
          _rpc('tools/call', name: 'read_ticket', arguments: {'id': 'T2'}),
        ),
      );
      expect(denied['error']['code'], -32602);
      final allowed = await _body(
        await server.handle(
          _rpc('tools/call', name: 'read_ticket', arguments: {'id': 'T1'}),
        ),
      );
      expect(allowed['result']['structuredContent'], {'id': 'T1'});
    },
  );

  test('SSE emits bounded monotonic progress and a terminal result', () async {
    final server = McpServer(
      name: 'Harpy',
      version: 'fixture',
      authorization: _authorization(),
      entries: [
        _entry(
          invoke: (context) {
            context
              ..progress(1, total: 2)
              ..progress(1, total: 2)
              ..progress(2, total: 2);
            return {
              'structuredContent': {'id': 'T1'},
            };
          },
        ),
      ],
    );
    final response = await server.handle(
      _rpc(
        'tools/call',
        name: 'read_ticket',
        progress: 'task',
        arguments: {'id': 'T1'},
      ),
    );
    expect(response.mimeType, 'text/event-stream');
    final data = (await response.readAsString())
        .split('\n')
        .where((line) => line.startsWith('data: '))
        .map((line) => jsonDecode(line.substring(6)))
        .toList();
    expect(data, hasLength(3));
    expect(data.take(2).map((item) => item['params']['progress']), [1, 2]);
    expect(data.last['result']['structuredContent'], {'id': 'T1'});
  });

  test('deadline keeps the execution slot until work really stops', () async {
    final pending = Completer<Map<String, Object?>>();
    final cancelled = Completer<McpCallContext>();
    final server = McpServer(
      name: 'Harpy',
      version: 'fixture',
      authorization: _authorization(),
      deadline: const Duration(milliseconds: 30),
      maxConcurrent: 1,
      entries: [
        _entry(
          invoke: (context) {
            cancelled.complete(context);
            return pending.future;
          },
        ),
      ],
    );
    final first = await server.handle(
      _rpc('tools/call', name: 'read_ticket', arguments: {'id': 'T1'}),
    );
    expect((await _body(first))['error']['message'], 'Operation timed out');
    expect((await cancelled.future).cancelled, isTrue);
    expect((await server.handle(_rpc('tools/list'))).statusCode, 503);
    pending.complete({});
    await Future<void>.delayed(Duration.zero);
    expect((await server.handle(_rpc('tools/list'))).statusCode, 200);
  });
}
