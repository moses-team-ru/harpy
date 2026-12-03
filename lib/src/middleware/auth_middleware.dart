import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/middleware/middleware.dart';
import 'package:shelf/shelf.dart' as shelf;

/// Validates HTTP credentials before invoking the application handler.
class AuthMiddleware implements Middleware {
  /// Creates authentication middleware with the configured credential validators.
  AuthMiddleware({
    this.jwtSecret,
    this.excludePaths = const [],
    this.customValidator,
    this.basicValidator,
  });

  /// JWT secret for built-in HS256 validation.
  final String? jwtSecret;

  /// Paths that bypass authentication.
  final List<String> excludePaths;

  /// Bearer validator that takes precedence over built-in JWT validation.
  final FutureOr<bool> Function(String token)? customValidator;

  /// Basic Auth validator. Basic credentials require an explicit validator.
  final FutureOr<bool> Function(String username, String password)?
      basicValidator;

  @override
  shelf.Middleware call() =>
      (shelf.Handler innerHandler) => (shelf.Request request) async {
            if (_shouldExcludePath(request.requestedUri.path)) {
              return innerHandler(request);
            }

            final authorization = request.headers['authorization'];
            if (authorization == null) return _unauthorizedResponse();

            Map<String, Object>? credentials;
            try {
              credentials = await _authenticate(authorization);
            } on Object catch (_) {
              // Credential data and validator exceptions are not safe to log or return.
              return _unauthorizedResponse();
            }
            if (credentials == null) return _unauthorizedResponse();

            return innerHandler(request.change(context: {
              ...request.context,
              ...credentials,
              'authenticated': true,
            }));
          };

  bool _shouldExcludePath(String path) => excludePaths.any((excludePath) {
        if (excludePath.endsWith('*')) {
          final prefix = excludePath.substring(0, excludePath.length - 1);
          return path.startsWith(prefix);
        }
        return path == excludePath;
      });

  Future<Map<String, Object>?> _authenticate(String authorization) async {
    final separator = authorization.indexOf(' ');
    if (separator < 0) return null;
    final scheme = authorization.substring(0, separator).toLowerCase();
    final credential = authorization.substring(separator + 1).trim();
    if (credential.isEmpty) return null;

    switch (scheme) {
      case 'bearer':
        final validator = customValidator;
        final approved = validator == null
            ? _validateJwt(credential)
            : await validator(credential);
        return approved ? {'auth_token': credential} : null;
      case 'basic':
        final validator = basicValidator;
        if (validator == null) return null;
        final decoded = utf8.decode(base64Decode(credential));
        final colon = decoded.indexOf(':');
        if (colon <= 0) return null;
        final username = decoded.substring(0, colon);
        final password = decoded.substring(colon + 1);
        return await validator(username, password)
            ? {'auth_username': username}
            : null;
      default:
        return null;
    }
  }

  bool _validateJwt(String token) {
    final secret = jwtSecret;
    final parts = token.split('.');
    if (secret == null || secret.isEmpty || parts.length != 3) return false;
    final [header, payload, signature] = parts;
    final digest = Hmac(sha256, utf8.encode(secret))
        .convert(utf8.encode('$header.$payload'));
    final expected = base64Url.encode(digest.bytes).replaceAll('=', '');
    if (signature.length != expected.length) return false;

    var difference = 0;
    for (var index = 0; index < expected.length; index++) {
      difference |= signature.codeUnitAt(index) ^ expected.codeUnitAt(index);
    }
    if (difference != 0) return false;

    final headerJson = jsonDecode(utf8.decode(base64Url.decode(header)));
    final claims = jsonDecode(utf8.decode(base64Url.decode(payload)));
    if (headerJson is! Map<String, dynamic> ||
        headerJson['alg'] != 'HS256' ||
        claims is! Map<String, dynamic> ||
        claims['iss'] is! String ||
        claims['sub'] is! String) {
      return false;
    }

    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    final expiry = claims['exp'];
    final notBefore = claims['nbf'];
    return (expiry == null && !claims.containsKey('exp') ||
            expiry is num && now < expiry) &&
        (notBefore == null && !claims.containsKey('nbf') ||
            notBefore is num && now >= notBefore);
  }

  shelf.Response _unauthorizedResponse() => shelf.Response.unauthorized(
        '{"error":"Unauthorized","message":"Authentication failed"}',
        headers: {
          'content-type': 'application/json',
          'www-authenticate': [
            if (basicValidator != null) 'Basic realm="Harpy"',
            if (customValidator != null ||
                jwtSecret != null ||
                basicValidator == null)
              'Bearer',
          ].join(', '),
        },
      );
}

/// Creates a Shelf middleware for HTTP credential validation.
shelf.Middleware auth({
  String? jwtSecret,
  List<String> excludePaths = const [],
  FutureOr<bool> Function(String token)? customValidator,
  FutureOr<bool> Function(String username, String password)? basicValidator,
}) =>
    AuthMiddleware(
      jwtSecret: jwtSecret,
      excludePaths: excludePaths,
      customValidator: customValidator,
      basicValidator: basicValidator,
    ).call();
