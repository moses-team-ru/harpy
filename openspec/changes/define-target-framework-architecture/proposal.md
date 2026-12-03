# Define the Target Harpy Framework Architecture

## Why

Harpy's active proposals describe individual features. Shared contracts and
release dependencies must be explicit before parallel implementation can
produce consistent HTTP, browser, MCP, and agent behavior.

## What Changes

- Define the end-state application, development, and execution boundaries.
- Specify shared operation schemas and diagnostics, secure forms and identity,
  durable background execution, harness infrastructure, versioned skills,
  and generated-code upgrades.
- Define the compatibility policy for Harpy Spec and other published formats.
- Assign merge gates to every active change and define how multiple agents may
  implement changes against reviewed contract revisions.

## Capabilities

### New Capabilities

- `application-contracts` defines operation inputs, validation, error mapping,
  and client contract generation.
- `browser-forms-and-auth` defines browser identity, form construction,
  submissions, and uploads.
- `durable-work` defines persisted jobs, inbox/outbox processing, and recovery.
- `run-infrastructure` defines isolation, shared run state, budgets, telemetry,
  verification, and evaluations.
- `agent-skills` defines discovery, compatibility, and integrity of skills.
- `generated-code-evolution` defines safe upgrades for generated resources.

### Modified Capabilities

- `harpy-spec` gains an explicit compatibility and migration policy.

## Impact

The architecture is a proposed target. The merge order does not mark runtime
capabilities implemented. Existing change proposals continue to own their
implementation and acceptance checks.
