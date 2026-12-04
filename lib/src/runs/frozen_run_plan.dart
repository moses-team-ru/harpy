import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Immutable acceptance contract captured before work starts.
class FrozenRunPlan {
  FrozenRunPlan._(
    this.revision,
    this.digest,
    this.requiredChecks,
    this.version,
    this.manifestVersion,
  );

  /// Freezes a resolved Harpy Spec from a reviewed Git revision.
  ///
  /// Plan commands remain with the resolver. Durable metadata stores their
  /// digest and required check identifiers without recording arguments.
  factory FrozenRunPlan.fromResolved(Map<String, Object?> plan) {
    final version = plan['version'];
    final manifestVersion = plan.containsKey('manifestVersion')
        ? plan['manifestVersion']
        : 1;
    final revision = plan['revision'];
    final acceptance = plan['acceptance'];
    final checks = plan['checks'];
    final documents = plan['documents'];
    if (version is! int ||
        version != 1 ||
        manifestVersion is! int ||
        (manifestVersion != 1 && manifestVersion != 2) ||
        revision is! String ||
        !_objectId.hasMatch(revision) ||
        acceptance is! List<Object?> ||
        acceptance.isEmpty ||
        checks is! Map<String, Object?> ||
        documents is! Map<String, Object?> ||
        documents.isEmpty ||
        documents.values.any((hash) => hash is! String || !isRunDigest(hash))) {
      throw const FormatException('Invalid resolved run plan');
    }
    final required = <String>{};
    for (final entry in acceptance) {
      final selected = entry is Map<String, Object?> ? entry['checks'] : null;
      if (selected is! List<Object?> || selected.isEmpty) {
        throw const FormatException('Acceptance scenario has no check');
      }
      for (final check in selected) {
        if (check is! String ||
            !isRunIdentifier(check) ||
            !checks.containsKey(check)) {
          throw const FormatException('Invalid required check');
        }
        final arguments = checks[check];
        if (arguments is! List<Object?> ||
            arguments.isEmpty ||
            arguments.any((argument) => argument is! String)) {
          throw const FormatException('Invalid check definition');
        }
        required.add(check);
      }
    }
    final hashed = Map<String, Object?>.of(plan);
    // The implicit v1 format must retain its historic plan digest.
    if (manifestVersion == 1) hashed.remove('manifestVersion');
    return FrozenRunPlan._(
      revision,
      digestRunBytes(utf8.encode(jsonEncode(_ordered(hashed)))),
      Set.unmodifiable(required),
      version,
      manifestVersion,
    );
  }

  /// Independent version of the resolved plan format.
  final int version;

  /// Version of the originally reviewed task manifest.
  final int manifestVersion;

  /// Reviewed Git object ID.
  final String revision;

  /// Digest over the resolved plan and all referenced document digests.
  final String digest;

  /// Frozen check coverage, deduplicated across scenarios.
  final Set<String> requiredChecks;
}

final _objectId = RegExp(r'^(?:[a-f0-9]{40}|[a-f0-9]{64})$');
final _digest = RegExp(r'^[a-f0-9]{64}$');
final _identifier = RegExp(r'^[a-z][a-z0-9_-]{0,79}$');

/// Whether [value] is a canonical SHA-256 digest.
bool isRunDigest(String value) => _digest.hasMatch(value);

/// Whether [value] is a bounded run contract identifier.
bool isRunIdentifier(String value) => _identifier.hasMatch(value);

/// Computes the content ID of a bounded run artifact.
String digestRunBytes(List<int> bytes) => sha256.convert(bytes).toString();

Object? _ordered(Object? value) {
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _ordered(value[key])};
  }
  if (value is List<Object?>) return value.map(_ordered).toList();
  return value;
}
