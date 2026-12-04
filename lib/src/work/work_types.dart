/// Persisted states of a durable job.
enum DurableJobState {
  /// Available when its scheduled time arrives.
  queued,

  /// Assigned to a worker for a bounded period.
  leased,

  /// The effect and completion are recorded.
  succeeded,

  /// The retry limit was reached.
  dead,

  /// A remote effect may have happened and needs reconciliation.
  uncertain,

  /// The worker cannot process this version or the job needs intervention.
  quarantined,
}

/// How a registered handler applies its effect.
enum DurableEffect {
  /// Commit a local effect and its completion in one transaction.
  local,

  /// Request a remote effect whose outcome can be uncertain.
  remote,

  /// Send the same persisted key on every remote retry.
  idempotentRemote,
}

/// Diagnostic identifiers for queue failures.
enum DurableWorkErrorCode {
  /// The idempotency key is already bound to different input.
  idempotencyConflict,

  /// The worker no longer owns a valid lease.
  leaseLost,

  /// No compatible operation is registered for this version.
  unsupportedOperation,

  /// The input failed application validation.
  invalidPayload,

  /// An operator lacks recovery permission or the job cannot be recovered.
  recoveryDenied,

  /// A requested action was denied.
  authorityDenied,

  /// The durable store could not complete the requested transaction.
  storageUnavailable,

  /// The transport cancelled the submission before admission.
  submissionCancelled,
}

/// A safe durable-work error without payloads or credentials.
final class DurableWorkException implements Exception {
  /// Creates a failure with a safe, machine-readable code.
  const DurableWorkException(this.code);

  /// The reason for the failure.
  final DurableWorkErrorCode code;

  @override
  String toString() => 'Durable work: ${code.name}';
}

/// A versioned queue operation registered by trusted application code.
final class DurableJobDefinition {
  /// Creates the handler contract and retry policy for a job version.
  DurableJobDefinition({
    required this.operation,
    required this.version,
    required this.validate,
    this.effect = DurableEffect.local,
    this.requiresApproval = false,
    this.maxAttempts = 5,
    this.retryDelay = const Duration(seconds: 1),
    this.maxRetryDelay = const Duration(minutes: 5),
  }) {
    if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}$').hasMatch(operation) ||
        version < 1 ||
        version > 2147483647 ||
        maxAttempts < 1 ||
        maxAttempts > 100 ||
        retryDelay.isNegative ||
        maxRetryDelay < retryDelay ||
        maxRetryDelay > const Duration(days: 30)) {
      throw ArgumentError('Invalid durable job definition.');
    }
  }

  /// The stable name of the operation.
  final String operation;

  /// The persisted input and handler version.
  final int version;

  /// Checks the detached job payload.
  final bool Function(Map<String, Object?> payload) validate;

  /// The effect and replay contract that applies to this version.
  final DurableEffect effect;

  /// Whether work enters this handler only through trusted approval admission.
  final bool requiresApproval;

  /// Maximum lease attempts before authorized recovery is required.
  final int maxAttempts;

  /// Initial retry delay.
  final Duration retryDelay;

  /// Upper bound on exponential backoff.
  final Duration maxRetryDelay;
}

/// Describes a checked job in a tenant's queue.
final class DurableJobSnapshot {
  /// Constructs a snapshot from a persisted job.
  const DurableJobSnapshot({
    required this.id,
    required this.tenantId,
    required this.operation,
    required this.version,
    required this.state,
    required this.attempts,
    required this.availableAt,
    required this.result,
    required this.reason,
  });

  /// A stable identity used to replay or reconcile downstream requests.
  final String id;

  /// The tenant scope for this job.
  final String tenantId;

  /// The registered operation.
  final String operation;

  /// The original job version.
  final int version;

  /// The persisted processing state.
  final DurableJobState state;

  /// Number of attempts in the current retry cycle.
  final int attempts;

  /// Time from which another attempt can be claimed.
  final DateTime availableAt;

  /// The saved, application-selected result, when available.
  final Map<String, Object?>? result;

  /// A framework reason for unresolved work.
  final String? reason;
}

/// An operator identity and decision for audited job recovery.
final class DurableRecoveryDecision {
  /// Creates an attributable decision for the job audit.
  const DurableRecoveryDecision({required this.actor, required this.reason});

  /// The operator's verified, stable identity.
  final String actor;

  /// A safe operator reason or ticket reference.
  final String reason;
}

/// A safe audit record for an already authorized job inspection.
final class DurableWorkAudit {
  /// Describes a persisted transition or operator decision.
  const DurableWorkAudit({
    required this.at,
    required this.transition,
    required this.actor,
    required this.reason,
  });

  /// The time of the recorded decision.
  final DateTime at;

  /// The stable transition identifier.
  final String transition;

  /// The authorized actor or approved caller identity digest.
  final String? actor;

  /// The recorded recovery reason or approval reference.
  final String? reason;
}

/// The verified reconciliation result for an uncertain remote effect.
enum DurableReconciliation {
  /// The downstream effect is confirmed to have happened.
  applied,

  /// The downstream effect is confirmed absent and the prior attempt cannot
  /// still dispatch it.
  absent,
}
