# Launch the Terminal Workspace

## Why

Developers need a persistent interactive CLI for browsing projects and preparing tasks. A startup illustration alone gives no access to the repository or workspace controls.

## What Changes

- Open a full-screen terminal workspace on interactive no-argument startup.
- Show the Harpy mark and a task composer between project navigation and Git or database inspection panels.
- Keep workspace information and keyboard shortcuts in a footer.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines the interactive entry point and its compact layout.

## Impact

This change ships the workspace shell, file and Git inspection, and local SQLite metadata. The broader agent and verification views are covered by the terminal workspace and harness proposals.
