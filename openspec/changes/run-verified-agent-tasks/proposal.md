# Run Verified Agent Tasks

## Why

An agent can report completion while the application fails its acceptance checks. A normal checkout also gives the agent access to a developer's existing edits and may expose unrelated local credentials.

## What Changes

- Create disposable candidate workspaces and isolate the agent process from the developer's working copy and unrelated credentials.
- Run checks independently against a candidate using the frozen Harpy Spec plan.
- Report the candidate diff, per-scenario evidence, and the actual run outcome.
- Support verification of a developer-created candidate without requiring an agent.

## Capabilities

### New Capabilities

- `agent-harness` defines task execution, independent verification, and result reporting.

### Modified Capabilities

None.

## Impact

Adds a local harness and a machine-readable reporting contract. Provider authentication, multi-agent scheduling, and approvals are specified in their own changes.
