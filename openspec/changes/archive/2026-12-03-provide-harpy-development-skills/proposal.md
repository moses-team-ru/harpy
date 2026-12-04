# Provide Harpy Development Skills

## Why

A framework assistant needs task-specific guidance and visible progress
through tool calls. Repeated command status lines obscure the conversation.

## What Changes

- Bundle Harpy workflows for setup, resources, data, and verification.
- Expose the workflows in the composer, shell, and local development MCP.
- Show agent activity in one row until a turn completes.

## Capabilities

### Modified Capabilities

- `project-cli` defines workflow selection and turn activity.

## Impact

Workspaces keep their selected workflow. The composer uses bundled
instructions even in provider profiles without tool access.
