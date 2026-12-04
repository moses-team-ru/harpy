/// Identity derived from verified credentials and trusted tenant policy.
final class VerifiedPrincipal {
  /// Creates a principal after authentication and tenant resolution.
  VerifiedPrincipal({
    required this.subject,
    required this.issuer,
    required this.tenantId,
    Set<String> permissions = const {},
    Set<String> scopes = const {},
  }) : permissions = Set.unmodifiable(permissions),
       scopes = Set.unmodifiable(scopes) {
    if ([subject, issuer, tenantId].any((value) => value.trim().isEmpty)) {
      throw ArgumentError(
        'A verified principal requires issuer, subject and tenant.',
      );
    }
  }

  /// Subject identifier in its issuer's namespace.
  final String subject;

  /// Trusted credential issuer.
  final String issuer;

  /// Tenant selected by trusted application policy.
  final String tenantId;

  /// Application permissions resolved for this tenant.
  final Set<String> permissions;

  /// Scopes granted by the authorization server.
  final Set<String> scopes;
}
