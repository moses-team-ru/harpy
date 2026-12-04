import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

import '../support/stub_http_client.dart';

void main() {
  final endpoint = Uri.parse('https://issuer.example/introspect');
  final introspection = McpIntrospection(
    endpoint: endpoint,
    clientId: 'service:name',
    clientSecret: 'fixture secret',
  );

  StubHttpClient fixture(String body, {int statusCode = HttpStatus.ok}) =>
      StubHttpClient(
        statusCode: statusCode,
        responseBody: body,
        contentType: ContentType.json,
      );

  Future<McpAccessToken?> verify(StubHttpClient client) =>
      HttpOverrides.runZoned(
        () => introspection.verify('fixture token&scope'),
        createHttpClient: (_) => client,
      );

  test('introspection requires a trusted HTTPS endpoint', () {
    expect(
      () => McpIntrospection(
        endpoint: Uri.parse('http://issuer.example/introspect'),
        clientId: 'service',
        clientSecret: 'fixture',
      ),
      throwsArgumentError,
    );
  });

  test(
    'introspection posts encoded credentials and resolves active claims',
    () async {
      final client = fixture(
        jsonEncode({
          'active': true,
          'iss': 'https://issuer.example',
          'sub': 'alice',
          'aud': ['https://app.example/mcp'],
          'scope': 'ticket:read ticket:write',
          'exp': 2000000000,
          'nbf': 1900000000,
        }),
      );
      final token = await verify(client);

      final request = client.requests.single;
      expect(request.url, endpoint);
      expect(request.followRedirects, isFalse);
      expect(
        request.contentType!.mimeType,
        'application/x-www-form-urlencoded',
      );
      expect(request.headers[HttpHeaders.acceptHeader], 'application/json');
      expect(
        request.headers[HttpHeaders.authorizationHeader],
        'Basic ${base64Encode(utf8.encode('service%3Aname:fixture+secret'))}',
      );
      expect(request.body, 'token=fixture+token%26scope');
      expect(token!.issuer, Uri.parse('https://issuer.example'));
      expect(token.subject, 'alice');
      expect(token.audiences, {'https://app.example/mcp'});
      expect(token.scopes, {'ticket:read', 'ticket:write'});
      expect(
        token.expiresAt,
        DateTime.fromMillisecondsSinceEpoch(2000000000000, isUtc: true),
      );
      expect(
        token.notBefore,
        DateTime.fromMillisecondsSinceEpoch(1900000000000, isUtc: true),
      );
      expect(client.closed, isTrue);
    },
  );

  test('inactive tokens and malformed claims provide no identity', () async {
    expect(await verify(fixture('{"active":false}')), isNull);
    expect(await verify(fixture('{"active":true,"sub":"alice"}')), isNull);
  });

  test('introspection rejects redirects and bounds the response', () async {
    final redirect = fixture('', statusCode: HttpStatus.found);
    await expectLater(verify(redirect), throwsA(isA<HttpException>()));
    expect(redirect.requests.single.followRedirects, isFalse);
    expect(redirect.closed, isTrue);
    await expectLater(verify(fixture(' ' * 32769)), throwsFormatException);
  });
}
