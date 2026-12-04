import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:harpy/src/mcp/mcp_authorization.dart';
import 'package:harpy/src/security/unique_json.dart';

/// Authenticated RFC 7662 introspection for an external OAuth server.
final class McpIntrospection {
  /// Configures a trusted HTTPS introspection service using client credentials.
  McpIntrospection({
    required this.endpoint,
    required this.clientId,
    required String clientSecret,
    this.timeout = const Duration(seconds: 4),
    this.maxResponseBytes = 32 * 1024,
  }) : _secret = clientSecret {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasFragment ||
        clientId.isEmpty ||
        clientSecret.isEmpty ||
        timeout <= Duration.zero ||
        maxResponseBytes < 1024) {
      throw ArgumentError('Invalid OAuth introspection configuration.');
    }
  }

  /// Trusted HTTPS OAuth introspection URL.
  final Uri endpoint;

  /// Confidential resource server client identity.
  final String clientId;

  /// Deadline for the complete verification request.
  final Duration timeout;

  /// Maximum size of a successful introspection document.
  final int maxResponseBytes;
  final String _secret;

  /// Resolves active claims while leaving resource-specific policy to Harpy.
  Future<McpAccessToken?> verify(String token) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await _introspect(client, token).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<McpAccessToken?> _introspect(HttpClient client, String token) async {
    final request = await client.postUrl(endpoint);
    request
      ..followRedirects = false
      ..headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      )
      ..headers.set(HttpHeaders.acceptHeader, 'application/json')
      ..headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64.encode(utf8.encode('${Uri.encodeQueryComponent(clientId)}:${Uri.encodeQueryComponent(_secret)}'))}',
      )
      ..write('token=${Uri.encodeQueryComponent(token)}');
    final response = await request.close();
    if (response.statusCode != 200 ||
        response.headers.contentType?.mimeType != 'application/json') {
      throw const HttpException('OAuth verification service unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw const FormatException(
          'OAuth introspection response exceeds limits',
        );
      }
      bytes.add(chunk);
    }
    final source = utf8.decode(bytes.takeBytes());
    requireUniqueJsonKeys(source);
    final claims = jsonDecode(source);
    if (claims is! Map<String, Object?>) {
      throw const FormatException('Invalid OAuth introspection response');
    }
    if (claims['active'] != true) return null;
    final issuer = claims['iss'];
    final subject = claims['sub'];
    final audience = claims['aud'];
    final scopes = claims['scope'];
    final expires = _instant(claims['exp']);
    final notBefore = _instant(claims['nbf']);
    final audiences = switch (audience) {
      final String value => {value},
      final List value when value.every((item) => item is String) =>
        value.cast<String>().toSet(),
      _ => <String>{},
    };
    final issuerUri = issuer is String ? Uri.tryParse(issuer) : null;
    if (issuerUri == null ||
        subject is! String ||
        audiences.isEmpty ||
        expires == null ||
        (claims['nbf'] != null && notBefore == null) ||
        (scopes != null && scopes is! String)) {
      return null;
    }
    return McpAccessToken(
      issuer: issuerUri,
      subject: subject,
      audiences: audiences,
      scopes: scopes is String
          ? scopes.split(' ').where((s) => s.isNotEmpty).toSet()
          : {},
      expiresAt: expires,
      notBefore: notBefore,
    );
  }

  DateTime? _instant(Object? value) =>
      value is int && value >= 0 && value <= 253402300799
      ? DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true)
      : null;
}
