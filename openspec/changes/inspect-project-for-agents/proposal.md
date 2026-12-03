# Inspect a Harpy Project for Coding Agents

## Why

A coding agent currently discovers routes, migrations, checks, and framework conventions by reading source files and guessing commands. A broken application can make runtime inspection unavailable just when those answers are needed.

## What Changes

- Add a project-scoped inspection command with versioned JSON output.
- Report known routes, migrations, verification commands, and actionable diagnostics without booting the app.
- Distinguish declared information from details that require a running application.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines machine-readable project inspection for coding agents.

## Impact

The package CLI gains a read-only inspection path. Existing projects can adopt it without changing their HTTP or database runtime.
