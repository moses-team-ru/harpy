## ADDED Requirements

### Requirement: Recover after task execution fails
`Task.run` SHALL report execution failures through its returned future and clear the running flag when execution completes.

#### Scenario: Execution throws before returning a future
- **WHEN** an eligible task's `execute` method throws synchronously
- **THEN** the future returned by `run` completes with that error
- **AND** a later call to `run` can invoke `execute` again

#### Scenario: Execution returns a failed future
- **WHEN** an eligible task's `execute` method returns a future that fails
- **THEN** the future returned by `run` completes with that error
- **AND** a later call to `run` can invoke `execute` again
