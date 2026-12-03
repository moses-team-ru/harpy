# Coordinate Multiple Agent Runs

## Why

Teams may use one agent to implement a task, another to review it, or several to produce alternative patches. Concurrent edits in a shared workspace undermine reproducibility, and an agent's review cannot establish that acceptance checks passed.

## What Changes

- Support single-agent execution, a sequential implementer and review flow, and parallel alternative candidates.
- Give each implementation candidate an independent workspace and a shared verification contract.
- Collect candidate diffs, independent verdicts, and review findings for explicit selection.

## Capabilities

### New Capabilities

- `agent-coordination` defines multi-agent roles, scheduling, candidate comparison, and reporting.

### Modified Capabilities

None.

## Impact

Adds coordinated execution on top of the verified harness and named provider profiles. The same task can compare different providers or different candidates from the same provider.
