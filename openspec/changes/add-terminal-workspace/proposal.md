# Add the Harpy Terminal Workspace

## Why

Agents, candidate patches, files, database state, and verification results currently have separate command-line entry points. Developers need one place to see which project is active, what an agent is changing, and whether the result passed its checks.

## What Changes

- Add a keyboard-first terminal workspace with a searchable project and workspace switcher.
- Show files, repository status and diffs, database schemas and migration status, and active and recent agent runs.
- Link proposed changes, approvals, and check results to the exact project, workspace, or candidate.
- Keep the interactive interface and non-interactive commands on the same inspection and harness services.

## Capabilities

### New Capabilities

- `terminal-workspace` defines project context, workspace navigation, developer inspection, and run review.

### Modified Capabilities

None.

## Impact

Adds a TUI to the Harpy CLI. Initial inspection builds on the project inspection, database metadata, and verified agent task proposals. The interface takes inspiration from Xiaomi MiMo Code's terminal-first interaction model and uses a distinct Harpy layout and startup mark.
