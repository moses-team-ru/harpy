## ADDED Requirements

### Requirement: Execute tasks in an isolated workspace
The harness SHALL run each candidate from the selected base in a separate workspace under the configured process isolation policy. It SHALL stop before launch when required policy controls are unavailable.

#### Scenario: A developer has unrelated work in progress
- **WHEN** an agent modifies files during a run
- **THEN** the agent's changes are confined to the candidate workspace and the user's working copy is unchanged

#### Scenario: The required isolation cannot be enforced
- **WHEN** execution policy checks fail during preparation
- **THEN** the run reports a preparation failure without launching the agent

### Requirement: Verify candidates independently
The harness SHALL compute acceptance from the frozen check configuration and trusted fixtures. It SHALL offer verification of a supplied candidate independently of any agent run.

#### Scenario: An agent replaces a test or reports success
- **WHEN** the candidate changes a test used by the task or claims that it succeeded
- **THEN** the verifier evaluates the candidate with the frozen acceptance checks and reports any changed test files

#### Scenario: Verification is incomplete
- **WHEN** a required check cannot execute or does not produce evidence
- **THEN** the run does not report verified success

### Requirement: Report the result with evidence
The harness SHALL emit a structured run result with the candidate diff reference, check outcomes mapped to acceptance scenarios, and baseline identifiers.

#### Scenario: A required scenario fails
- **WHEN** independent verification observes a failed required check
- **THEN** the run reports failure and identifies the affected scenario

#### Scenario: A user cancels a running task
- **WHEN** the harness receives cancellation
- **THEN** it stops the owned run processes and records a cancelled outcome
