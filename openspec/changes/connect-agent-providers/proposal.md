# Connect Agent Providers

## Why

A team may use different coding agents and authentication modes across laptops and CI. A single Harpy interface should let users select profiles while preserving each agent's native authentication and tool capabilities.

## What Changes

- Support installed Codex and Claude Code through explicit native launcher profiles.
- Support local ACP-compatible agents through a common provider adapter.
- Support an existing provider login for interactive work and explicitly referenced provider credentials for headless runs where the provider supports them.
- Normalize readiness, progress, permission requests, cancellation, and exit outcomes for the harness.

## Capabilities

### New Capabilities

- `agent-providers` defines profile discovery, authentication boundaries, and adapter behavior.

### Modified Capabilities

None.

## Impact

Harpy can launch more than one supported agent with the same task and verification contract. Provider authentication and sandbox compatibility must be demonstrated for each advertised profile and mode.
