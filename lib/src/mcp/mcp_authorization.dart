import 'dart:async';

import 'package:harpy/src/security/verified_principal.dart';

/// Claims obtained through verified signatures or authenticated introspection.
final class McpAccessToken {
  /// Describes a verified access token accepted from the configured verifier.
  McpAccessToken({
    required this.issuer,
    required this.subject,
    required Set<String> audiences,
    required Set<String> scopes,
    required this.expiresAt,
    this.notBefore,
  }) : audiences = Set.unmodifiable(audiences),
       scopes = Set.unmodifiable(scopes);

  /// Configured authorization server issuer.
  final Uri issuer;

  /// Subject from the verified access token.
  final String subject;

  /// Resources for which the credential was issued.
  final Set<String> audiences;

  /// Scopes associated with this policy or credential.
  final Set<String> scopes;

  /// Instant when the credential expires.
  final DateTime expiresAt;

  /// Earliest instant when the credential is valid.
  final DateTime? notBefore;
}

/// OAuth protected resource policy for an MCP endpoint.
final class McpAuthorization {
  /// Creates a policy backed by a trusted verifier and tenant resolver.
  McpAuthorization({
    required this.resource,
    required this.issuer,
    required this.verifyToken,
    required this.resolvePrincipal,
    Set<String> scopes = const {},
    DateTime Function()? clock,
  }) : scopes = Set.unmodifiable(scopes),
       _clock = clock ?? DateTime.now {
    for (final uri in [resource, issuer]) {
      if (uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment ||
          uri.hasQuery ||
          uri.toString().contains(RegExp(r'["\\\s]'))) {
        throw ArgumentError(
          'Expected an HTTPS URI without credentials, query or fragment.',
        );
      }
    }
    if (scopes.any((scope) => !_scopePattern.hasMatch(scope))) {
      throw ArgumentError('Invalid OAuth scope.');
    }
  }

  static final _scopePattern = RegExp(r'^[\x21\x23-\x5B\x5D-\x7E]+$');

  /// Canonical identifier for the protected resource.
  final Uri resource;

  /// Configured authorization server issuer.
  final Uri issuer;

  /// Scopes associated with this policy or credential.
  final Set<String> scopes;
  final DateTime Function() _clock;

  /// Validates the token cryptographically or via authenticated introspection.
  final FutureOr<McpAccessToken?> Function(String token) verifyToken;

  /// Maps verified issuer and subject to the current tenant and permissions.
  final FutureOr<VerifiedPrincipal?> Function(McpAccessToken token)
  resolvePrincipal;

  /// Canonical RFC 9728 discovery document location.
  Uri get metadataUri => resource.replace(
    path: '/.well-known/oauth-protected-resource${resource.path}',
  );

  /// Public protected resource metadata.
  Map<String, Object?> get metadata => {
    'resource': resource.toString(),
    'authorization_servers': [issuer.toString()],
    'bearer_methods_supported': ['header'],
    if (scopes.isNotEmpty) 'scopes_supported': scopes.toList(),
  };

  /// Builds a bearer challenge pointing to resource metadata.
  String challenge({String? error, String? scope}) =>
      'Bearer resource_metadata="$metadataUri"'
      '${error == null ? '' : ', error="$error"'}'
      '${scope == null ? '' : ', scope="$scope"'}';

  /// Resolves a current principal from a valid bearer credential.
  Future<VerifiedPrincipal?> authenticate(String credential) async {
    final token = await verifyToken(credential);
    final now = _clock();
    if (token == null ||
        token.issuer != issuer ||
        token.subject.trim().isEmpty ||
        !token.audiences.contains(resource.toString()) ||
        !token.expiresAt.isAfter(now) ||
        (token.notBefore?.isAfter(now) ?? false)) {
      return null;
    }
    final principal = await resolvePrincipal(token);
    if (principal == null ||
        principal.subject != token.subject ||
        principal.issuer != issuer.toString() ||
        !token.expiresAt.isAfter(_clock())) {
      return null;
    }
    return VerifiedPrincipal(
      subject: principal.subject,
      issuer: principal.issuer,
      tenantId: principal.tenantId,
      permissions: principal.permissions,
      scopes: token.scopes.intersection(principal.scopes),
    );
  }
}
