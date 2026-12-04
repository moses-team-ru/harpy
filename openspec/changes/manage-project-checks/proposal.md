# Manage Project Checks

## Why

The terminal workspace can run Dart analysis and tests and display the last local result. Developers need durable run history, project-defined local pipelines, and access to the remote CI runs for the same repository and revision.

## What Changes

- Add a Checks tab for local and CI history, step attempts, logs, test reports, and artifacts.
- Define versioned local profiles with dependent steps, editable in Harpy and tracked in Git. Support live worktree runs and runs from an isolated commit.
- Connect GitHub Actions and GitLab CI repositories. Offer provider-supported dispatch, cancellation, retry, and manual jobs. Open CI definitions in the workspace for ordinary Git edits.
- Offer a combined action that verifies an isolated commit locally and dispatches CI when the same revision can be pinned.
- Route the existing terminal verification commands through Checks and preserve the default behavior and JSON contract of the standalone verification CLI.

## Capabilities

### New Capabilities

- `project-checks`: Local pipelines, remote CI integrations, durable run evidence, and the Checks tab.

### Modified Capabilities

- `project-cli`: Terminal `/verify` uses the selected project's default local profile. Terminal `/checks` opens its latest in-scope verification result or the Checks view.

## Impact

Affects the terminal workspace, local execution and storage, and outbound CI connections. Agent acceptance continues to use the existing registered checks and candidate evidence contract. Provider workflow files remain project-owned.
