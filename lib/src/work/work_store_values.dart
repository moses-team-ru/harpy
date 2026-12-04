import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:harpy/src/work/work_json.dart';
import 'package:harpy/src/work/work_types.dart';

final _random = Random.secure();
final _referenceName = RegExp(r'^[a-zA-Z][a-zA-Z0-9._-]{0,127}$');
final _referenceValue = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:/-]{0,255}$');

/// Rejects a Future before a synchronous SQLite effect can commit partially.
T requireSynchronousWork<T>(T value) {
  if (value is Future<Object?>) {
    unawaited(value.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    throw StateError('The SQLite work callback must complete synchronously.');
  }
  return value;
}

/// Builds a stable registry for a worker pool.
Map<(String, int), DurableJobDefinition> registerWorkDefinitions(
  Iterable<DurableJobDefinition> definitions,
) {
  final registry = <(String, int), DurableJobDefinition>{};
  for (final definition in definitions) {
    final key = (definition.operation, definition.version);
    if (registry.containsKey(key)) {
      throw ArgumentError('Duplicate durable job definition.');
    }
    registry[key] = definition;
  }
  return Map.unmodifiable(registry);
}

/// Creates an opaque job identity usable as a downstream idempotency key.
String newWorkId() =>
    base64UrlEncode(List.generate(24, (_) => _random.nextInt(256)));

/// Rejects empty, oversized, and control-bearing persistence identifiers.
void checkWorkIdentifier(String value) {
  if (!isWorkIdentifier(value)) {
    throw ArgumentError('Invalid durable work identifier.');
  }
}

/// Whether a value can serve as a bounded durable work identifier.
bool isWorkIdentifier(String value) =>
    value.isNotEmpty &&
    value.length <= 512 &&
    !value.codeUnits.any((unit) => unit < 32 || unit == 127);

/// Encodes detached data with a stable public failure when input is invalid.
String encodeDurableData(Map<String, Object?> data) {
  try {
    return encodeWorkJson(data);
  } on FormatException {
    throw const DurableWorkException(DurableWorkErrorCode.invalidPayload);
  }
}

/// Checks registered data and computes its common queue dedupe identity.
({String content, String references, String digest}) validateWorkInput(
  DurableJobDefinition definition,
  Map<String, Object?> payload,
  Map<String, String> secretReferences,
) {
  if (secretReferences.length > 50 ||
      secretReferences.entries.any(
        (entry) =>
            !_referenceName.hasMatch(entry.key) ||
            !_referenceValue.hasMatch(entry.value),
      )) {
    throw const DurableWorkException(DurableWorkErrorCode.invalidPayload);
  }
  final content = encodeDurableData(payload);
  if (!definition.validate(decodeWorkJson(content))) {
    throw const DurableWorkException(DurableWorkErrorCode.invalidPayload);
  }
  final references = encodeDurableData(secretReferences);
  final digest = workJsonDigest(
    encodeWorkJson({
      'version': definition.version,
      'payload': workJsonDigest(content),
      'secretReferences': workJsonDigest(references),
    }),
  );
  return (content: content, references: references, digest: digest);
}

/// Deserializes the selected job metadata without exposing its payload.
DurableJobSnapshot readWorkSnapshot(Map<String, Object?> row) =>
    DurableJobSnapshot(
      id: row['id']! as String,
      tenantId: row['tenant_id']! as String,
      operation: row['operation']! as String,
      version: row['version']! as int,
      state: DurableJobState.values.byName(row['state']! as String),
      attempts: row['attempts']! as int,
      availableAt: workInstant(row['available_at']! as int),
      result: row['result'] == null
          ? null
          : decodeWorkJson(row['result']! as String),
      reason: row['reason'] as String?,
    );

/// Reads a durable outcome or operator decision by database time.
DurableWorkAudit readWorkAudit(Map<String, Object?> row) => DurableWorkAudit(
  at: workInstant(row['at']! as int),
  transition: row['transition']! as String,
  actor: row['actor'] as String?,
  reason: row['reason'] as String?,
);

/// Reads an instant from the durable store's UTC millisecond representation.
DateTime workInstant(int timestamp) =>
    DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true);

/// Applies the shared retry rules after a failed or abandoned lease.
({DurableJobState state, String reason, int delay}) workFailure(
  Map<String, Object?> row, {
  required bool dispatched,
  required bool expired,
}) {
  if (dispatched && row['effect'] == DurableEffect.remote.name) {
    return (
      state: DurableJobState.uncertain,
      reason: 'remoteUnconfirmed',
      delay: 0,
    );
  }
  final attempts = row['attempts']! as int;
  if (attempts >= (row['max_attempts']! as int)) {
    return (state: DurableJobState.dead, reason: 'attemptsExhausted', delay: 0);
  }
  final initial = row['retry_delay']! as int;
  final maximum = row['max_retry_delay']! as int;
  return (
    state: DurableJobState.queued,
    reason: expired ? 'leaseExpired' : 'attemptFailed',
    delay: min(maximum, initial * (1 << min(attempts - 1, 30))),
  );
}
