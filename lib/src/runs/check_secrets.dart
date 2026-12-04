import 'dart:async';

/// Opaque value intended for trusted verifier input.
final class CheckSecret {
  /// Wraps a secret obtained from trusted deployment configuration.
  CheckSecret(String value) : _value = value {
    if (value.isEmpty || value.contains('\x00')) {
      throw ArgumentError('Invalid trusted check credential.');
    }
  }

  final String _value;

  /// Supplies this secret to a trusted process or authenticated client.
  String revealForTrustedCheck() => _value;

  @override
  String toString() => '[REDACTED]';
}

/// Resolves logical fixture credentials only for registered trusted checks.
///
/// The grant map lives in deployment configuration. Manifest references,
/// candidate code and provider output cannot add grants or choose secret
/// provider endpoints.
final class CheckSecretReferences {
  /// Associates a frozen check identifier with allowed credential references.
  CheckSecretReferences({
    required Map<String, Set<String>> grants,
    required FutureOr<CheckSecret?> Function(String reference) lookup,
  }) : _grants = Map.unmodifiable({
         for (final entry in grants.entries)
           entry.key: Set<String>.unmodifiable(entry.value),
       }),
       _lookup = lookup {
    final identifiers = RegExp(r'^[a-z][a-z0-9-]{0,95}$');
    if (grants.entries.any(
      (entry) =>
          !identifiers.hasMatch(entry.key) ||
          entry.value.any((reference) => !identifiers.hasMatch(reference)),
    )) {
      throw ArgumentError(
        'Invalid trusted credential reference configuration.',
      );
    }
  }

  final Map<String, Set<String>> _grants;
  final FutureOr<CheckSecret?> Function(String reference) _lookup;

  /// Resolves a granted reference pinned to the independent check.
  ///
  /// Returns null for denied or unavailable credentials and omits backend
  /// exception details from callers and evidence.
  Future<CheckSecret?> resolve(String check, String reference) async {
    if (!(_grants[check]?.contains(reference) ?? false)) return null;
    try {
      return await _lookup(reference);
    } on Object {
      return null;
    }
  }
}
