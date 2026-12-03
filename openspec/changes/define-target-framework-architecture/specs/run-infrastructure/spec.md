## ADDED Requirements

### Requirement: Require an enforceable execution profile

The controller SHALL require a disposable Linux guest or registered isolated Linux worker for execution and verification. It SHALL verify the selected image, runner identity, effective filesystem and process isolation, network policy, and resource limits before launch. The host SHALL support read-only planning and report inspection independently of runner availability.

#### Scenario: A registered runner cannot enforce the requested policy

- **WHEN** a required control cannot be verified
- **THEN** Harpy records a preparation failure and launches neither the agent nor candidate code
- **AND** the developer can inspect the plan and failure report

### Requirement: Confine each candidate to its environment

Each candidate SHALL receive its own environment from the reviewed base, with writes confined to its workspace and scratch space. The runner SHALL exclude ambient host files, credentials, privileged sockets, and other processes. Network access SHALL default to denied and be limited by task policy. Runner registration and provider login SHALL confer no execution permission.

#### Scenario: Two candidates run against one dirty checkout

- **WHEN** two alternatives run from one reviewed revision
- **THEN** each sees only its reviewed inputs and authorized writable paths
- **AND** both are isolated from the host checkout and each other's workspaces

### Requirement: Persist execution outcomes separately from verification verdicts

The controller SHALL assign stable run, group, candidate, and attempt identifiers and persist the baseline and lifecycle transitions. It SHALL append one terminal execution outcome per attempt, preserving preparation failure, cancellation, budget exhaustion, and interruption distinctly. The independent verified verdict SHALL be recorded separately and require committed evidence.

#### Scenario: A retry succeeds after an interrupted attempt

- **WHEN** a new attempt completes after a previous one was interrupted
- **THEN** both terminal outcomes remain in the run record
- **AND** the new attempt earns its own independent verification verdict

### Requirement: Reconcile and cancel owned executions

A worker lease SHALL identify owned execution for recovery. On cancellation, the controller SHALL stop admitting work, signal owned executions, and release resources after confirmation. Lost contact before termination is confirmed SHALL leave an interrupted or cleanup-pending outcome until reconciliation. Completion SHALL retain bounded evidence before disposable execution state is removed.

#### Scenario: A controller restarts with an expired worker lease

- **WHEN** ownership or the execution outcome can no longer be established
- **THEN** the controller records the interruption and reconciles only resources owned by that run
- **AND** it withholds verification and does not launch a replacement for the same attempt

#### Scenario: The developer cancels a group

- **WHEN** a group with active and queued candidates is cancelled
- **THEN** queued candidates remain unstarted and active owned executions receive cancellation
- **AND** each outcome and any unresolved cleanup is reported

### Requirement: Share local run state across clients

Harpy SHALL store run state, event cursors, budget reservations, evidence references, and verdicts in local SQLite outside the checkout. CLI, TUI, and coordination SHALL use the same state contract. The directory SHALL honor `HARPY_STATE_DIR`, retain the existing XDG/POSIX resolver, and default to `%LOCALAPPDATA%/Harpy` on Windows.

#### Scenario: The developer reopens a completed run from a different client

- **WHEN** the TUI opens a run completed by the CLI
- **THEN** it reads the same baseline, events, check outcomes, and artifact references

### Requirement: Commit and retain bounded evidence

Harpy SHALL store bounded diffs and evidence as content-addressed artifacts, with digests and retention state in SQLite. It SHALL commit evidence before publishing a verdict that depends on it. Retention expiry SHALL record availability without changing verdicts. Remote submission and report export SHALL require explicitly authorized scope and redaction.

#### Scenario: The controller stops during evidence publication

- **WHEN** a controller exits before the required evidence commits
- **THEN** recovery withholds a verdict that depends on that incomplete evidence
- **AND** reconciliation may remove unreferenced artifacts while retaining evidence committed by any run

#### Scenario: An artifact expires before later inspection

- **WHEN** a developer opens the original verdict
- **THEN** the verdict is unchanged and the artifact is listed as expired

### Requirement: Record limits and measured usage

Trusted policy SHALL set run and group time, token, and spend limits. The controller SHALL enforce wall-clock limits independently of provider reporting and reserve protected verification capacity when required. It SHALL record usage per phase and candidate with measurement source, currency, pricing version, and confirmed, estimated, or unavailable status.

#### Scenario: A provider omits usage in a report-only profile

- **WHEN** the provider cannot supply usage for a dimension with a soft limit
- **THEN** the report displays that dimension as unavailable or explicitly estimated
- **AND** Harpy continues to enforce the wall-clock limit

### Requirement: Reserve strict budgets before dispatch

The controller SHALL atomically reserve conservative upper bounds for billable requests against strict run and group caps, including known retries and outstanding work. Strict caps SHALL require boundable admission and reconcilable usage. Unreconciled usage SHALL retain its reservation. A depleted cap SHALL stop admission and report budget exhaustion separately from verification failure.

#### Scenario: Parallel candidates approach a shared monetary cap

- **WHEN** the remaining group budget can cover only one of two requests
- **THEN** the controller admits at most one and reports the other as budget-blocked
- **AND** the blocked request is never submitted to the provider

#### Scenario: A native provider cannot bound its consumption

- **WHEN** a selected adapter cannot enforce a strict token or monetary cap
- **THEN** Harpy rejects the profile before billable dispatch
- **AND** the compatibility report identifies the unsupported budget dimension

### Requirement: Freeze the independent acceptance contract

The harness SHALL freeze the reviewed revision, resolved Harpy Spec, check definitions, required scenarios, fixtures, and their digests before execution. It SHALL pass bounded candidate artifacts to a separate verifier, with trusted checks and fixtures outside candidate write access. Only trusted observations SHALL determine the verdict. Changed candidate tests SHALL be visible in the report.

#### Scenario: A candidate changes its own acceptance test

- **WHEN** a candidate changes tests or prints a success claim
- **THEN** Harpy reports the modifications and evaluates the candidate using the frozen checks

### Requirement: Require complete evidence for a verified verdict

Selective feedback MAY prioritize checks and reuse immutable setup artifacts. A verified verdict SHALL require passing evidence for every required scenario against the exact candidate digest and frozen baseline and check bundle. Missing coverage, policy rejection, timeouts, and setup failures SHALL remain visible.

#### Scenario: Fast feedback skips an unrelated required check

- **WHEN** an iteration runs only relevant checks
- **THEN** the report identifies the checked subset and its candidate digest
- **AND** a verified verdict requires passing evidence for the full required set

### Requirement: Gate releases on reproducible regression evaluations

Release CI SHALL run a versioned suite of reviewed tasks with fixed fixtures, check bundles, expected safety decisions, and deterministic fake providers. Reports SHALL record inputs, policy, failures, interventions, timing, and usage provenance. Real-provider pilots SHALL compare documented profiles against reviewed baselines, with model and provider variability reported separately.

#### Scenario: A real-provider result improves on the pilot baseline

- **WHEN** the team compares paired runs of a reviewed task suite
- **THEN** the comparison records the model, profile, check bundle, limits, outcomes, and usage
- **AND** the deterministic release gate stays unchanged

### Requirement: Preserve evidence of flaky checks

The harness SHALL retain attempts and flag conflicting outcomes under comparable inputs. Unresolved flaky or incomplete evidence for a required check SHALL block a verified verdict. Quarantine and changes to required coverage SHALL require review and a new baseline.

#### Scenario: The same required check passes and fails on replay

- **WHEN** matching inputs produce conflicting outcomes
- **THEN** the report retains both attempts and flags the inconsistency
- **AND** the required check cannot certify the candidate until the issue is resolved

### Requirement: Resolve secrets at the authorized consumer

Harpy SHALL resolve trusted secret references at execution for the declared consumer and use. Resolved secrets SHALL stay outside task manifests, model context, command arguments, ambient environments, progress, and evidence. Candidate code SHALL have no access to verifier credentials. Fixture credentials SHALL be scoped and short-lived where supported.

#### Scenario: A test needs a credential to exercise a local fixture

- **WHEN** a frozen check is authorized to use a configured fixture secret
- **THEN** only its designated trusted consumer receives the value
- **AND** the candidate, provider, UI, and exported report receive no secret value

### Requirement: Replay run progress from persisted events

The controller SHALL emit persisted events indexed by run and candidate with increasing per-run sequence. CLI and TUI clients SHALL resume from a persisted sequence or receive a current snapshot if earlier events expired. A disconnected client SHALL leave execution and outcome unchanged. Runtime MCP progress SHALL follow the protocol's correlation and capabilities.

#### Scenario: The terminal UI reconnects while verification is active

- **WHEN** the terminal reconnects with its last persisted sequence
- **THEN** it resumes from subsequent events or a current snapshot
- **AND** it converges on the same result as the CLI

### Requirement: Correlate telemetry under explicit export policy

Harpy SHALL define stable OpenTelemetry spans for admission, execution, provider calls, verification, and cleanup. Trace context SHALL correlate run, group, and candidate identifiers where applicable. Telemetry SHALL exclude raw prompts, tool payloads, secrets, and evidence by default. Export SHALL require explicit configuration, independently of local safety and verification records.

#### Scenario: An exporter subscribes to run telemetry

- **WHEN** telemetry export is enabled for a run
- **THEN** the exporter receives only approved correlated attributes
- **AND** local records retain safety and verification events irrespective of export
