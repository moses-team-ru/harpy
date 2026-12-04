# Extend terminal run evidence

## Why

The terminal workspace supports reviewing and applying local candidates.
Verified agent runs also need their evidence and permission requests in the
project where they started.

## What Changes

- Link run progress, permission requests, candidate comparison and required
  scenario evidence to the owning workspace.
- Verify that switching context preserves pending runs and ignores stale results.
- Exercise keyboard-only access, error handling and concurrent candidate runs.

## Capabilities

### Modified Capabilities

- `terminal-workspace` gains project-scoped run evidence and acceptance coverage.

## Impact

Depends on the run and event APIs of the verified harness. Local candidate
review, verification and apply continue to use the terminal-workspace spec.
