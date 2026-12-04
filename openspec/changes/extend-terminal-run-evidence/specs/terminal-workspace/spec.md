## ADDED Requirements

### Requirement: Preserve active run ownership on project switches
The terminal workspace SHALL keep active runs and pending responses associated
with their original workspace when the operator changes projects.

#### Scenario: Switch while an agent is running
- **WHEN** the user navigates to a different project while an agent run is active
- **THEN** the interface shows the new project context and the existing run remains associated with its original workspace

### Requirement: Review run results and permissions in context
The terminal workspace SHALL link active and recent runs to their workspace, task plan, candidate diff, and verification evidence.

#### Scenario: A required check fails
- **WHEN** the harness reports a failed required scenario
- **THEN** the terminal view identifies the scenario, failed check, and evidence associated with that run
