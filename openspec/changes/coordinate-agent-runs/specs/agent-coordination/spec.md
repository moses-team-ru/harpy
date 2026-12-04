## ADDED Requirements

### Requirement: Support single, sequential, and parallel agent workflows
The harness SHALL support a selected single agent, a sequential implementation and review workflow, and parallel alternatives.

#### Scenario: A reviewer examines a verified candidate
- **WHEN** the review role receives a candidate and its verification report
- **THEN** the reviewer can submit findings without changing the candidate or its independent verification verdict

#### Scenario: Multiple agents produce alternatives
- **WHEN** the harness starts parallel candidates for one task
- **THEN** each candidate uses an independent workspace and the same base and acceptance contract
- **AND** no candidate is applied or merged without an explicit developer action

### Requirement: Bound and report group execution
The harness SHALL enforce configured group concurrency and duration limits and provide a per-candidate outcome.

#### Scenario: The user cancels a group
- **WHEN** the user cancels a run group
- **THEN** the harness stops active owned candidates, leaves remaining candidates unstarted, and reports their outcomes separately

#### Scenario: Candidates use different verification bundles
- **WHEN** a user attempts to compare candidates with different required check sets or fixtures
- **THEN** the report marks the results as incomparable
