## ADDED Requirements

### Requirement: Navigate workspaces and files in the Project view
Harpy SHALL expose one Project view with distinct Workspaces and Project Files sections.

#### Scenario: Move from workspace selection to file navigation
- **WHEN** the user moves between the sections with the keyboard or mouse
- **THEN** the Project tab stays active and the newly focused section is distinguishable

### Requirement: Work in Local mode without an agent
Harpy SHALL default each workspace to Local mode and allow users to select Local or an available development agent. Workspace inspection and verification SHALL remain available in either mode.

#### Scenario: Run checks before selecting an agent
- **WHEN** the user opens a workspace and invokes `/verify` in Local mode
- **THEN** Harpy runs the local checks without launching an agent

### Requirement: Report local verification results
The `harpy verify` command SHALL run Dart analysis and tests from the selected directory and return a failure code when either check fails. The optional `--json` mode SHALL report each check's exit code.

#### Scenario: A project check fails
- **WHEN** a user runs `harpy verify --json` and a check returns a nonzero exit code
- **THEN** the JSON reports the failed check and the CLI exits with a nonzero code


### Requirement: Show activity during development turns
Harpy SHALL show a waiting indicator after submitting a Codex turn from
the composer. It SHALL clear the indicator on the first reply or when the
turn terminates.

#### Scenario: A delayed development reply
- **WHEN** the installed Codex profile is selected and a submitted turn has yet to produce a reply
- **THEN** the composer displays the submitted text and a waiting indicator
- **AND** the indicator clears when the reply appears

### Requirement: Restore local workspace preferences
Harpy SHALL restore the workspace's saved development profile, explicitly
registered projects, selected inspector, and database references on startup.
New workspaces SHALL use the Local profile by default.

#### Scenario: Restart a configured workspace
- **WHEN** the user selects an installed agent and reopens Harpy from the same workspace
- **THEN** the chosen profile is active after startup

### Requirement: Inspect existing databases from the workspace
Harpy SHALL support opening existing SQLite files by path and inspecting
PostgreSQL schema through a URI supplied by an environment variable. The
inspector SHALL open connections on request, perform read-only inspection,
and save successful connection references without credentials.

#### Scenario: Inspect a PostgreSQL database
- **WHEN** the user provides an environment variable name with a valid PostgreSQL URI
- **THEN** Harpy displays the visible tables and views
- **AND** Harpy stores only the environment variable name as the PostgreSQL connection reference
