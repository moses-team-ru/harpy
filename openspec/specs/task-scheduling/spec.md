# Task Scheduling

## Purpose

Define task registration, execution, and timer management.

## Requirements

### Requirement: Register application tasks
Harpy SHALL require the scheduler to be enabled before accepting tasks. An enabled scheduler SHALL skip disabled tasks and duplicate IDs.

#### Scenario: Add a task before enabling the scheduler
- **WHEN** an application calls `addTask` before `enableScheduler`
- **THEN** the call raises a state error

#### Scenario: Register an instant task
- **WHEN** an application registers an enabled instant task with a new ID
- **THEN** the scheduler starts the task immediately without waiting for an HTTP request

#### Scenario: Register a periodic task
- **WHEN** an application registers an enabled periodic task with a new ID
- **THEN** the scheduler starts a timer with the task's configured interval

#### Scenario: Register a scheduled task
- **WHEN** an application registers an enabled scheduled task with a new ID
- **THEN** the scheduler checks once per minute for a match between the current UTC hour and minute and the task's configured hour and minute

### Requirement: Prevent overlapping task executions
`Task.run` SHALL skip execution when a task is disabled or its previous execution is still running.

#### Scenario: Run a task with pending work
- **GIVEN** a task's execution future is pending
- **WHEN** the task is asked to run again
- **THEN** the second call completes without invoking `execute` again

### Requirement: Cancel registered timers
The scheduler SHALL cancel a timed task's timer when it removes that task or stops all tasks.

#### Scenario: Stop the scheduler
- **WHEN** the scheduler stops with periodic or scheduled tasks registered
- **THEN** it cancels their timers and clears the task registry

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
