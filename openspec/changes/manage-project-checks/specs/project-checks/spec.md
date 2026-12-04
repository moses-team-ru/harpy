## ADDED Requirements

### Requirement: Inspect checks for the selected project

Harpy SHALL open Checks from the keyboard, command palette, or status indicator. It SHALL identify the project, worktree, and branch or detached SHA. It SHALL list local and CI runs with source, status, revision, time, and duration. The view SHALL filter by source, worktree, branch, or commit. Details SHALL list stages when available, steps or jobs, and attempts. The view SHALL remain usable in narrow terminals and without color.

#### Scenario: Inspect a failed run in a narrow terminal

- **WHEN** the user opens a run with a failed step or job in a narrow terminal
- **THEN** Harpy opens the details with the first failed step or job selected
- **AND** the user can open its log and return to the run list with the keyboard

#### Scenario: Change project during a run

- **WHEN** the user switches projects while a local or CI run is active
- **THEN** Checks shows the newly selected project
- **AND** the active run remains associated with its original project

### Requirement: Show a pipeline graph and separate step output

Checks SHALL show a pipeline graph with links for configured dependencies or sequential order. It SHALL mark each step with a readable status label and a visual symbol. Color, when enabled, SHALL distinguish step states. Harpy SHALL open the selected step's output on request and highlight recognized diagnostic severities.

#### Scenario: Inspect the output of a failed step

- **WHEN** a user opens the log of a failed step from the graph
- **THEN** Checks shows only that step's output
- **AND** the user can return to the previously selected step in the graph

### Requirement: Configure local profiles in the repository

Harpy SHALL read and edit versioned local profiles in Git. Profiles SHALL support a project default, execution context, and named steps with commands, working directories, dependencies, timeouts, reports, and artifacts. Harpy SHALL validate the configuration before saving or running it and report invalid fields. Opening a project or profile SHALL leave commands unexecuted.

#### Scenario: Save an invalid dependency graph

- **WHEN** a profile references a missing step or contains a cycle
- **THEN** Harpy reports the invalid dependency
- **AND** it retains the previously saved definition

#### Scenario: Edit a configuration that changed on disk

- **WHEN** the configuration changes on disk while the user is editing it
- **THEN** Harpy reports the conflict and preserves both the on-disk version and the pending edits for review

### Requirement: Execute and retry local pipelines

Harpy SHALL run a profile or a selected step with its prerequisites. Independent steps SHALL support bounded parallelism. Failed prerequisites SHALL block dependent steps. Harpy SHALL isolate checkouts and allow at most one active run per writable worktree. It SHALL record each step outcome, terminate affected process trees on cancellation or timeout, and suppress further affected steps.

#### Scenario: Cancel a running profile

- **WHEN** the user cancels a profile with running and queued steps
- **THEN** Harpy terminates the running process trees, stops scheduling the queued steps, and records cancellation

#### Scenario: Retry a failure that consumed a prerequisite output

- **WHEN** a failed step is selected for retry
- **THEN** Harpy retains the original attempt and reuses prerequisite outputs only when their recorded inputs and artifacts are available and match
- **AND** it reruns any required prerequisite that cannot be reused

### Requirement: Record the revision of local work

Harpy SHALL identify local runs as live worktree runs or isolated commit runs. A live run SHALL record its worktree and observed revision and change state at start and finish. An isolated run SHALL record the repository, exact commit, and effective pipeline definition identity. A live run SHALL remain labelled as live even when Git reports a clean worktree. Harpy SHALL record a retry on changed inputs as a new run linked to the original.

#### Scenario: Edit files during a live run

- **WHEN** the worktree changes during a run and Harpy observes the change
- **THEN** it displays the observed difference and keeps the result scoped to that live worktree

#### Scenario: Repeat an isolated run after switching branches

- **WHEN** the user repeats a recorded isolated run at the original revision
- **THEN** Harpy uses the recorded commit and effective profile definition
- **AND** if either is unavailable, Harpy explains the blocker before any command starts

### Requirement: Persist and recover local execution

Local runs SHALL continue when the terminal workspace closes normally. Harpy SHALL persist run and attempt state, bounded logs, and retained evidence separately from view state. A reopened workspace SHALL reconnect to active runs. If Harpy cannot prove that a run continued after its executor was lost, it SHALL reconcile surviving processes where possible and show an interrupted or unresolved state. Recovery SHALL avoid starting the same commands again automatically.

#### Scenario: Reopen a workspace during a run

- **WHEN** the terminal closes while a local step is producing output and the executor remains available
- **THEN** reopening Checks restores the run and displays stored and new output without starting another process

### Requirement: Inspect run evidence

Harpy SHALL make available logs searchable and scrollable and allow following new output. It SHALL show the originating step and attempt, truncation, and evidence availability. Supported test reports SHALL show aggregate results and individual failures. Harpy SHALL list declared or provider-reported artifacts and offer an explicit open or download action when available. Malformed, expired, and permission-restricted evidence SHALL appear separately from the execution outcome.

#### Scenario: A test report is malformed

- **WHEN** a completed job provides a report that Harpy cannot parse
- **THEN** Harpy preserves the reported job outcome and shows the report error with the available log

### Requirement: Connect and inspect remote CI

Harpy SHALL connect to GitHub Actions and GitLab CI. It SHALL suggest a Git remote mapping and accept an explicit host and repository. Credentials SHALL be referenced separately. Checks SHALL show provider identities, results, available evidence, and links. When refresh fails, Harpy SHALL retain cached results and show their freshness and the reason for the failure.

#### Scenario: Reopen Checks while the CI provider is unavailable

- **WHEN** Harpy has previously loaded runs and the provider is unreachable
- **THEN** it displays cached runs with their freshness and the failed refresh state

### Requirement: Manage provider runs through available actions

Harpy SHALL offer supported dispatch, cancellation, retries, and manual jobs according to provider capabilities and permissions. It SHALL distinguish accepted requests, confirmed results, and unresolved requests. Harpy SHALL reconcile unresolved requests without automatically repeating them.

#### Scenario: A dispatch request times out after transmission

- **WHEN** Harpy cannot determine whether a provider received the request
- **THEN** it shows the request as unresolved and looks for a provable result without sending a duplicate

#### Scenario: A job action is unavailable

- **WHEN** a selected job cannot be retried through the connection or the provider rejects the action
- **THEN** Harpy shows the reason and keeps the last confirmed provider state

### Requirement: Inspect and select CI dispatch inputs

Before dispatch, Harpy SHALL display the destination, workflow or pipeline, selected ref, and available input fields. Harpy SHALL offer to open the mapped definition and explain when its source cannot be resolved.

#### Scenario: Prepare CI for a different branch

- **WHEN** the user selects a workflow and changes the ref in the dispatch form
- **THEN** Harpy displays the selected ref and its available inputs before sending a request

### Requirement: Verify the same revision locally and in CI

Harpy SHALL link exact outcomes within the mapped repository and SHA. The strict combined action SHALL dispatch CI only after the full isolated profile passes and the provider can pin the verified SHA. Harpy SHALL check the reported SHA, show any mismatch separately, and leave Git refs and local changes untouched.

#### Scenario: The available branch cannot pin the verified revision

- **WHEN** the selected source is a mutable remote ref and the provider cannot pin its revision
- **THEN** Harpy explains that the combined action cannot guarantee the selected commit
- **AND** it offers standalone local verification and standalone CI dispatch

#### Scenario: Local verification passes at a pinned revision

- **WHEN** a complete isolated profile passes and the target can be pinned
- **THEN** Harpy dispatches CI for that revision and links the runs after confirming the reported commit

#### Scenario: Local verification fails

- **WHEN** the local profile fails, is cancelled, or cannot complete
- **THEN** Harpy preserves its result and leaves CI undispatched

### Requirement: Continue from local verification to ref-based dispatch

For a ref-only connection, Harpy SHALL let the user proceed from successful isolated verification to the standalone dispatch form. It SHALL show the verified SHA, selected ref, and how the provider selects a revision. Dispatch SHALL require explicit submission from that form.

#### Scenario: The selected ref moves after local verification

- **WHEN** the user dispatches by ref after local success and CI reports a different SHA
- **THEN** Harpy shows both revisions and keeps the outcomes separate

### Requirement: Protect credentials and bound retained data

Harpy SHALL keep credentials and entered secrets out of stored request parameters and project configuration. It SHALL sanitize terminal control sequences and redact known local secrets before saving or displaying output. Harpy SHALL bound retained data, parsing, and extraction. Artifact opening or extraction SHALL require user intent and enforce safe paths.

#### Scenario: A declared artifact escapes its output root

- **WHEN** an artifact path resolves outside its permitted output root
- **THEN** Harpy reports the invalid artifact and leaves the external path untouched
