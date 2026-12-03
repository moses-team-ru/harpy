# Run Local Workspace Verification

## Why

Developers need to move between workspaces and files in one project navigator and run regular project checks whether or not a development agent is selected.

## What Changes

- Group workspaces and project files in separate sections of the Project view.
- Offer Local as the default profile and let users select an installed agent when needed.
- Save the selected profile, registered projects, inspector, and database references in user-local state.
- Start and continue Codex turns in separate Git checkouts with visible waiting and cancellation.
- Inspect an existing SQLite or PostgreSQL schema from the database pane.
- Run Dart analysis and tests independently of agent selection with `harpy verify` and `/verify`.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines the unified Project view, local verification, development turns, and database inspection.

## Impact

The terminal workspace and command-line entry point use the same local verification runner. This change runs checks in the selected checkout. The isolated candidate runner and task contract have separate specifications.
