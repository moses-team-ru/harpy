import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

shelf.Request request(String authorization, {String path = '/private'}) =>
    shelf.Request('GET', Uri.parse('http://localhost$path'),
        headers: {'Authorization': authorization});

shelf.Response authenticated(shelf.Request request) {
  expect(request.context['authenticated'], isTrue);
  return shelf.Response.ok('accepted');
}

String signedToken(String secret) {
  String encode(Object data) =>
      base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
  final claims = '${encode({'alg': 'HS256'})}.${encode({
        'iss': 'harpy-tests',
        'sub': 'test-user',
      })}';
  final signature =
      Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(claims));
  return '$claims.${base64Url.encode(signature.bytes).replaceAll('=', '')}';
}

void main() {
  test('Basic authentication requires an explicit validator', () async {
    final credentials = base64Encode(utf8.encode('user:test-password'));
    final handler = auth()(authenticated);
    expect((await handler(request('Basic $credentials'))).statusCode, 401);
  });

  test('accepts Basic auth only when its validator approves', () async {
    final handler = auth(
      basicValidator: (username, password) async =>
          username == 'user' && password == 'test:password',
    )((request) {
      expect(request.context['auth_username'], 'user');
      return authenticated(request);
    });
    for (final (password, status) in [('test:password', 200), ('wrong', 401)]) {
      final credentials = base64Encode(utf8.encode('user:$password'));
      expect((await handler(request('Basic $credentials'))).statusCode, status);
    }
  });

  test('honors a Bearer validator denial and keeps validator errors private',
      () async {
    final handler = auth(customValidator: (token) {
      if (token == 'throws') throw StateError('private validation details');
      return token == 'approved';
    })(authenticated);

    expect((await handler(request('Bearer approved'))).statusCode, 200);
    expect((await handler(request('Bearer declined'))).statusCode, 401);
    final failure = await handler(request('Bearer throws'));
    expect(failure.statusCode, 401);
    expect(await failure.readAsString(), isNot(contains('private validation')));
  });

  test('accepts a signed HS256 token and rejects a wrong signature', () async {
    const secret = 'test signing secret';
    final handler = auth(jwtSecret: secret)(authenticated);
    expect((await handler(request('Bearer ${signedToken(secret)}'))).statusCode,
        200);
    expect(
        (await handler(request('Bearer ${signedToken('wrong secret')}')))
            .statusCode,
        401);
    expect((await handler(request('Bearer malformed'))).statusCode, 401);
  });

  test('an excluded path skips credential validation', () async {
    final handler = auth(
      excludePaths: ['/public'],
      customValidator: (_) => throw StateError('validator should not run'),
    )((_) => shelf.Response.ok('public'));
    expect((await handler(request('Bearer test', path: '/public'))).statusCode,
        200);
  });

  test('downstream errors propagate after credential validation', () async {
    final handler = auth(customValidator: (_) => true)((_) {
      throw const FormatException('downstream failure');
    });
    await expectLater(handler(request('Bearer test')), throwsFormatException);
  });

  test('header logging redacts credentials and preserves the request',
      () async {
    final logs = <String>[];
    final handler = logging(logHeaders: true, logger: logs.add)((request) {
      expect(request.headers['authorization'], 'Bearer test-token');
      expect(request.headers['proxy-authorization'], 'Basic test-proxy');
      expect(request.headers['cookie'], 'session=test-session');
      return shelf.Response.ok('ok');
    });
    await handler(shelf.Request(
      'GET',
      Uri.parse('http://localhost/private'),
      headers: {
        'aUtHoRiZaTiOn': 'Bearer test-token',
        'Proxy-Authorization': 'Basic test-proxy',
        'Cookie': 'session=test-session',
        'X-Request-Id': 'test-request',
      },
    ));
    final output = logs.join('\n');
    expect(output, contains('[REDACTED]'));
    expect(output, contains('test-request'));
    for (final secret in ['test-token', 'test-proxy', 'test-session']) {
      expect(output, isNot(contains(secret)));
    }
  });
}
