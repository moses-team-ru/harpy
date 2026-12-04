import 'dart:async';
import 'dart:io';

import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/security/verified_principal.dart';

/// Trusted claims produced by signature verification or issuer introspection.
final class VerifiedAccessToken {
  /// Captures authenticated claims without copying the token into the principal.
  VerifiedAccessToken({
    required this.issuer,
    required this.subject,
    required Iterable<String> audiences,
    required this.expiresAt,
    required Iterable<String> scopes,
    this.notBefore,
  }) : audiences = Set.unmodifiable(audiences),
       scopes = Set.unmodifiable(scopes);

  /// Authorization server identifier.
  final String issuer;

  /// Authenticated token subject.
  final String subject;

  /// Intended resource audiences.
  final Set<String> audiences;

  /// Token expiry.
  final DateTime expiresAt;

  /// Explicit activation time, if supplied by the issuer.
  final DateTime? notBefore;

  /// Granted access token scopes.
  final Set<String> scopes;
}

/// Verifies an access token using pinned keys or an authenticated authority.
///
/// Return null for invalid credentials. This is a trust boundary: a JWT payload
/// decoded without verifying its signature cannot serve as this callback.
typedef VerifyAccessToken =
    FutureOr<VerifiedAccessToken?> Function(String token);

/// Resolves trusted tenant membership and app capabilities from a token subject.
typedef ResolveTokenMembership =
    FutureOr<VerifiedPrincipal?> Function(VerifiedAccessToken token);

/// HTTP bearer adapter for use with an external identity provider.
final class BearerOperationIdentity {
  /// Requires the configured issuer, audience and scopes after verification.
  BearerOperationIdentity({
    required this.issuer,
    required this.audience,
    required this.verify,
    required this.resolveMembership,
    Iterable<String> requiredScopes = const [],
    DateTime Function()? clock,
  }) : requiredScopes = Set.unmodifiable(requiredScopes),
       _clock = clock ?? DateTime.now {
    if (issuer.trim().isEmpty ||
        audience.trim().isEmpty ||
        this.requiredScopes.any((scope) => scope.trim().isEmpty)) {
      throw ArgumentError('Invalid bearer identity policy');
    }
  }

  /// Exact trusted issuer identifier.
  final String issuer;

  /// This API's configured resource audience.
  final String audience;

  /// External token signature verification or authenticated introspection.
  final VerifyAccessToken verify;

  /// Trusted mapping from subject to membership and permissions.
  final ResolveTokenMembership resolveMembership;

  /// Access token scopes required on the bound endpoint.
  final Set<String> requiredScopes;

  final DateTime Function() _clock;
  static final _authorization = RegExp(
    r'^Bearer +([A-Za-z0-9._~+/=-]+)$',
    caseSensitive: false,
  );

  /// Authenticates this request without accepting tenant or grant assertions.
  Future<VerifiedPrincipal?> resolve(Request request) async {
    final value = request.headers[HttpHeaders.authorizationHeader];
    if (value == null || value.length > 8192) return null;
    final match = _authorization.firstMatch(value);
    if (match == null || match.end != value.length) return null;
    final VerifiedAccessToken? token;
    try {
      token = await verify(match[1]!);
    } on Object {
      return null;
    }
    final now = _clock();
    if (token == null ||
        token.issuer != issuer ||
        token.subject.trim().isEmpty ||
        !token.audiences.contains(audience) ||
        !token.expiresAt.isAfter(now) ||
        (token.notBefore?.isAfter(now) ?? false)) {
      return null;
    }
    if (!token.scopes.containsAll(requiredScopes)) {
      throw OperationProblem(
        'operation.insufficient_scope',
        403,
        'Operation forbidden',
      );
    }
    final principal = await resolveMembership(token);
    if (principal == null ||
        principal.subject != token.subject ||
        principal.issuer != issuer ||
        !token.expiresAt.isAfter(_clock())) {
      return null;
    }
    return VerifiedPrincipal(
      subject: principal.subject,
      issuer: principal.issuer,
      tenantId: principal.tenantId,
      permissions: principal.permissions,
      scopes: token.scopes,
    );
  }
}
