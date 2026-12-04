## Why

A non-async `Task.execute` implementation can throw before returning its future. This leaves the task marked as running, so every subsequent run is skipped.

## What Changes

- Report synchronous execution failures through the future returned by `Task.run`.
- Release the running state when execution succeeds or fails, allowing later runs.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `task-scheduling` defines how an execution failure is reported and when a task can run again.

## Impact

Affects `Task.run` and callers that await or attach error handling to its result. The task constructors and scheduler registration APIs stay the same.
