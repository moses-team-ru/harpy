## ADDED Requirements

### Requirement: Persist and lease registered durable jobs

Harpy SHALL enqueue registered, versioned jobs durably by tenant and operation
using a scoped deduplication key when provided. It SHALL claim a job atomically
with an expiring lease and fence stale workers from completion. The scheduler
SHALL use a stable occurrence key when enqueuing a scheduled job. A supported
adapter SHALL demonstrate these properties with concurrent workers.

#### Scenario: A worker resumes after its lease expired

- **WHEN** another worker acquires the job after a lease expires
- **THEN** only the current lease owner can record completion
- **AND** an operation that already committed can be replayed without repeating its local effect

#### Scenario: A scheduler restarts during an occurrence

- **WHEN** the same scheduled occurrence is enqueued again
- **THEN** the queue keeps one scheduled job in that occurrence's scope

### Requirement: Recover durable effects and deliveries

Harpy SHALL preserve accepted webhook event identity across queue
integration and restart. It SHALL commit supported local effects and their
completion records together. It SHALL record outbound work before dispatch
and require downstream idempotency or reconciliation of uncertain outcomes
before retrying a remote effect.

#### Scenario: The dispatcher stops after receipt

- **WHEN** a process stops after acknowledging a webhook and before dispatch
- **THEN** another process can resume from the durable receipt
- **AND** a repeated delivery cannot repeat a committed local effect

#### Scenario: A remote outcome is uncertain

- **WHEN** a worker loses contact after dispatching an outbound effect
- **THEN** the job is marked uncertain until its outcome is reconciled or a downstream idempotency guarantee permits retry

### Requirement: Limit retries and support recovery across upgrades

Harpy SHALL apply configured retry bounds, backoff and retention. It SHALL
expose exhausted and uncertain outcomes for scoped review and audit requeue
decisions. A job payload SHALL identify its schema version and remain
processable or explicitly quarantined during a rolling upgrade. Job
payloads SHALL use authorized secret references instead of credential values.

#### Scenario: Retries are exhausted during a rolling upgrade

- **WHEN** a job reaches its attempt limit after a worker rollout
- **THEN** it remains visible for operator recovery with its payload version and reason
- **AND** only an authorized and auditable decision can requeue it
