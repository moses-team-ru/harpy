# Define Harpy Spec

## Why

OpenSpec captures behavior, design, and implementation tasks. The Harpy harness also needs a structured contract that identifies the scenarios to verify, their trusted checks, and the workspace in which a task can run.

## What Changes

- Define a versioned Harpy Spec task manifest with references to OpenSpec and stable scenario and check identifiers.
- Resolve manifests into a reviewable run plan with checks and permissions drawn from trusted configuration.
- Provide validation and a machine-readable plan before launching any task.

## Capabilities

### New Capabilities

- `harpy-spec` defines machine-readable planning and scenario-to-check traceability.

### Modified Capabilities

None.

## Impact

Harpy continues to maintain OpenSpec proposals and archive history. The harness consumes a resolved task contract. This proposal adds a declarative format alongside the existing specs and does not require migrating the archive.
