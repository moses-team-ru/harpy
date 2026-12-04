# Scaffold an Agent-Ready Resource

## Why

Harpy can scaffold an application, but an agent adding a feature still has to discover how to connect the database, API, browser view, and verification steps. A small end-to-end generator gives us a way to test whether Harpy can improve the work from a requested change to verified behavior.

## What Changes

- Add an opt-in resource generator with a machine-readable preview of its planned files.
- Generate editable Dart code for a SQLite resource, an HTTP read endpoint, and a server-rendered list that uses the same read operation.
- Generate synthetic fixtures, data-access tests, and an English OpenSpec draft for the feature.
- Compare the workflow with the current Harpy scaffold using a controlled agent evaluation.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines reproducible resource scaffolding and verification.

## Impact

The first slice extends the existing CLI, SQLite, and HTTP stack with an optional server-rendered view. The initial audience is small Dart and Flutter teams building internal applications. This is a product hypothesis to validate with task results and developer observations.
