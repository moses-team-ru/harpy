## ADDED Requirements

### Requirement: Switch projects and workspaces with explicit context
The terminal workspace SHALL let users select registered projects and their workspaces with the keyboard. It SHALL identify the current project, workspace, checkout, and database environment before starting or applying work.

#### Scenario: Switch while an agent is running
- **WHEN** the user navigates to a different project while an agent run is active
- **THEN** the interface shows the new project context and the existing run remains associated with its original workspace

#### Scenario: Return to an earlier workspace
- **WHEN** the user returns to a workspace with a draft or previously selected view
- **THEN** the interface restores the corresponding workspace context

### Requirement: Inspect project files and repository changes
The terminal workspace SHALL offer file search and read-only file preview, and display Git branch or detached revision, locally known upstream status, and staged, unstaged, and untracked changes for the selected workspace.

#### Scenario: Inspect a candidate diff while the main workspace is dirty
- **WHEN** the user selects a candidate from the run view
- **THEN** the interface shows the candidate diff against its recorded base and identifies the separate main workspace state

#### Scenario: View a file before sending a task
- **WHEN** a user opens a project file or a diff
- **THEN** the preview is local and the file contents are included as explicit prompt context only when the user selects them for that task

### Requirement: Inspect databases in the selected workspace
The terminal workspace SHALL display the database profile and environment and present available schema and migration metadata using read-only access.

#### Scenario: Switch to another database profile
- **WHEN** a user selects a different configured database profile
- **THEN** the UI identifies the new target before connecting and does not reuse data from the previous profile

#### Scenario: A database profile contains credentials
- **WHEN** a user inspects the profile or a connection failure
- **THEN** the interface shows the alias and sanitized status without exposing credentials

### Requirement: Review run results and permissions in context
The terminal workspace SHALL link active and recent runs to their workspace, task plan, candidate diff, and verification evidence.

#### Scenario: A required check fails
- **WHEN** the harness reports a failed required scenario
- **THEN** the terminal view identifies the scenario, failed check, and evidence associated with that run

#### Scenario: Applying a candidate would conflict
- **WHEN** the current destination differs from the reviewed base and the patch cannot be applied cleanly
- **THEN** the interface reports the conflict and leaves the destination unchanged

### Requirement: Preserve keyboard access when terminal size changes
The workspace SHALL keep its primary views reachable by keyboard at wide and narrow terminal sizes and use visible text for status indicators.

#### Scenario: Resize to a narrow terminal
- **WHEN** the terminal becomes too narrow for the expanded layout
- **THEN** the interface switches to a compact layout that preserves the selected view and access to the other primary views

### Requirement: Navigate with a mouse or the command palette
The terminal workspace SHALL expose its primary views through clickable tabs and a searchable keyboard command palette. Mouse clicks SHALL select entries, and wheel input SHALL navigate the pointed-at panel.

#### Scenario: Select the Agents tab with a mouse
- **WHEN** a supported terminal reports a click on the Agents tab
- **THEN** the workspace focuses the Agents view

### Requirement: Select a local agent profile
The Agents view SHALL show the availability of recognized local executables and let the user select an available profile for the current workspace.

#### Scenario: Select an installed agent
- **WHEN** the user selects a listed agent found on the executable path
- **THEN** the workspace displays the selected profile without starting a task

### Requirement: Manage a local task board
The Board view SHALL let users add cards and move them between Backlog, In progress, Review, and Done. It SHALL persist card state separately for each local project.

#### Scenario: Move a task and reopen its project
- **WHEN** a user moves a task to a different column and then reopens the project
- **THEN** the task remains in the chosen column
