import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

final _endpoint = Uri.parse('http://localhost/tickets');

void main() {
  test('CORS answers preflight with the configured policy', () async {
    const origin = 'https://app.example.invalid';
    final handler = const CorsMiddleware(
      origin: origin,
      allowedMethods: ['GET', 'PATCH'],
      allowedHeaders: ['Content-Type'],
      credentials: true,
      maxAge: 300,
    ).call()((_) => fail('Preflight must bypass the downstream handler'));

    final response = await handler(shelf.Request('OPTIONS', _endpoint));

    expect(response.statusCode, 200);
    expect(
      response.headers,
      containsPair('access-control-allow-origin', origin),
    );
    expect(response.headers['access-control-allow-methods'], 'GET, PATCH');
    expect(response.headers['access-control-allow-headers'], 'Content-Type');
    expect(response.headers['access-control-allow-credentials'], 'true');
    expect(response.headers['access-control-max-age'], '300');
  });

  test('CORS preserves downstream status, headers, and body', () async {
    final handler = cors()(
      (_) => shelf.Response.notFound('missing', headers: {'x-example': 'kept'}),
    );

    final response = await handler(shelf.Request('GET', _endpoint));

    expect(response.statusCode, 404);
    expect(response.headers['access-control-allow-origin'], '*');
    expect(response.headers['access-control-allow-credentials'], isNull);
    expect(response.headers['x-example'], 'kept');
    expect(await response.readAsString(), 'missing');
  });

  test('protected routes challenge requests without credentials', () async {
    final handler = AuthMiddleware(
      basicValidator: (_, _) => fail('No credentials to validate'),
      customValidator: (_) => fail('No credentials to validate'),
    ).call()((_) => fail('The downstream handler requires credentials'));

    final response = await handler(shelf.Request('GET', _endpoint));

    expect(response.statusCode, 401);
    expect(
      response.headers[HttpHeaders.wwwAuthenticateHeader],
      'Basic realm="Harpy", Bearer',
    );
  });

  test('Harpy.enableAuth protects routes in the server pipeline', () async {
    final app = Harpy()
      ..enableAuth(
        excludePaths: ['/public'],
        customValidator: (token) async => token == 'fixture',
      )
      ..get('/public', (_, response) => response.text('public'))
      ..get('/private', (_, response) => response.text('private'));
    addTearDown(() => app.close(force: true));
    final server = await app.serve(host: '127.0.0.1', port: 0);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    Future<(int, String)> request(String path, {String? token}) async {
      final request = await client.getUrl(
        Uri(scheme: 'http', host: '127.0.0.1', port: server.port, path: path),
      );
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close();
      return (
        response.statusCode,
        await response.transform(utf8.decoder).join(),
      );
    }

    expect(await request('/public'), (200, 'public'));
    expect((await request('/private')).$1, 401);
    expect((await request('/private', token: 'declined')).$1, 401);
    expect(await request('/private', token: 'fixture'), (200, 'private'));
  });

  test(
    'logging forwards the full body and bounds the logged preview',
    () async {
      final body = '${'a' * 4096}private tail';
      final logs = <String>[];
      final handler = LoggingMiddleware(logBody: true, logger: logs.add).call()(
        (request) async => shelf.Response.ok(await request.readAsString()),
      );

      final response = await handler(
        shelf.Request('POST', _endpoint, body: body),
      );

      expect(await response.readAsString(), body);
      expect(logs, contains(contains('[truncated]')));
      expect(logs.join('\n'), isNot(contains('private tail')));
    },
  );

  test('logging skips credential-bearing request bodies', () async {
    final logs = <String>[];
    final handler = logging(logBody: true, logger: logs.add)(
      (request) async => shelf.Response.ok(await request.readAsString()),
    );

    final response = await handler(
      shelf.Request(
        'POST',
        _endpoint,
        headers: {'Authorization': 'Bearer fixture'},
        body: 'credential-bearing data',
      ),
    );

    expect(await response.readAsString(), 'credential-bearing data');
    expect(logs.join('\n'), isNot(contains('credential-bearing data')));
  });

  test(
    'database middleware exposes the documented request extension',
    () async {
      final db = await Database.connect({'type': 'sqlite', 'path': ':memory:'});
      addTearDown(db.close);
      final request = shelf.Request(
        'GET',
        _endpoint,
        context: {'trace': 'value'},
      );

      expect(request.database, isNull);
      expect(() => request.db, throwsStateError);

      final handler = database(db)((updated) {
        expect(updated.context['trace'], 'value');
        expect(updated.database, same(db));
        expect(updated.db, same(db));
        return shelf.Response.ok('ok');
      });

      expect((await handler(request)).statusCode, 200);
    },
  );
}
