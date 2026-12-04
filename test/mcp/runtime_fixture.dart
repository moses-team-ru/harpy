// Local loopback fixture for the independent MCP client smoke test.
import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  final resource = Uri.parse('https://fixture.example.test/mcp');
  final issuer = Uri.parse('https://issuer.example.test');
  final endpoint = McpServer(
    authorization: McpAuthorization(
      resource: resource,
      issuer: issuer,
      scopes: {'ticket:read'},
      verifyToken: (token) => token != 'fixture'
          ? null
          : McpAccessToken(
              issuer: issuer,
              subject: 'alice',
              audiences: {resource.toString()},
              scopes: {'ticket:read'},
              expiresAt: DateTime.now().add(const Duration(minutes: 5)),
            ),
      resolvePrincipal: (token) => VerifiedPrincipal(
        issuer: issuer.toString(),
        subject: token.subject,
        tenantId: 'fixture',
        scopes: token.scopes,
      ),
    ),
    name: 'harpy-fixture',
    version: '1.0.0',
    entries: [
      for (final kind in McpKind.values)
        McpEntry(
          kind: kind,
          identifier: kind == McpKind.resource
              ? 'harpy://fixture/ticket'
              : 'ticket',
          scope: 'ticket:read',
          definition: {
            'description': 'Demonstration ticket',
            if (kind == McpKind.resource) 'name': 'ticket',
            if (kind == McpKind.tool) 'inputSchema': {'type': 'object'},
          },
          visibleTo: (principal) => principal.tenantId == 'fixture',
          permits: (_, _) => true,
          invoke: (_, _) => switch (kind) {
            McpKind.tool => {
              'content': [
                {'type': 'text', 'text': 'T1'},
              ],
            },
            McpKind.prompt => {
              'messages': [
                {
                  'role': 'user',
                  'content': {'type': 'text', 'text': 'T1'},
                },
              ],
            },
            McpKind.resource => {
              'contents': [
                {'uri': 'harpy://fixture/ticket', 'text': 'T1'},
              ],
            },
          },
        ),
    ],
  );
  final server = await shelf_io.serve(
    endpoint.handle,
    InternetAddress.loopbackIPv4,
    0,
  );
  stdout.writeln(jsonEncode({'port': server.port}));
  await stdin.first;
  await server.close(force: true);
}
