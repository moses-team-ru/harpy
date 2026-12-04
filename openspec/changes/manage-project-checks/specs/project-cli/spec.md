## MODIFIED Requirements

### Requirement: Work in Local mode without an agent

Harpy SHALL default each workspace to Local mode and allow users to select Local or an available development agent. Workspace inspection and verification SHALL remain available in either mode. Terminal `/verify` SHALL run the selected project's default local profile using the current workspace context. If the project has no pipeline configuration, `/verify` SHALL offer the existing Dart checks for Dart projects and show setup guidance for other projects. Terminal `/checks` SHALL open the latest verification result for the current worktree, or the Checks view when there is no result. An invalid configured profile SHALL produce a configuration error.

#### Scenario: Run checks before selecting an agent

- **WHEN** the user opens a workspace and invokes `/verify` in Local mode
- **THEN** Harpy runs the default local checks without launching an agent
- **AND** `/checks` opens the recorded result after the run

#### Scenario: Open checks in a different worktree

- **WHEN** the user runs verification in one worktree, switches to another worktree, and invokes `/checks`
- **THEN** Harpy opens the second worktree's Checks view with its own verification context
