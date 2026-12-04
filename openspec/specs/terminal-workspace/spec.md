# Terminal Workspace

## Purpose

Provide local project navigation, inspection, and candidate review in the Harpy CLI.

## Requirements

### Requirement: Switch projects and workspaces with explicit context
The terminal workspace SHALL let users select registered projects and their workspaces with the keyboard. It SHALL identify the current project, workspace, checkout, and database environment before starting or applying work.

#### Scenario: Return to an earlier workspace
- **WHEN** the user returns to a workspace with a draft or previously selected view
- **THEN** the interface restores the corresponding workspace context

### Requirement: Inspect project files and repository changes
The terminal workspace SHALL offer file search and read-only file preview, and display Git branch or detached revision, locally known upstream status, and staged, unstaged, and untracked changes for the selected workspace.

#### Scenario: Inspect a candidate diff while the main workspace is dirty
- **WHEN** the user reviews a candidate while the source checkout has local changes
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

### Requirement: Preserve pilot candidates across workspace sessions
The terminal workspace SHALL keep a stable candidate ID and record the source checkout, repository, base revision, target branch, and any linked board card. It SHALL let the user list and reopen retained candidates independently of the active provider conversation.

#### Scenario: Reopen a candidate after restarting Harpy
- **WHEN** a user starts a new conversation or restarts Harpy after an agent turn
- **THEN** the user can list and reopen the earlier candidate with its changes intact

#### Scenario: Open a missing or moved worktree
- **WHEN** the saved candidate worktree is missing or no longer belongs to the source repository
- **THEN** Harpy reports that the worktree is unavailable

### Requirement: Bind candidate checks to a reviewed commit
The terminal workspace SHALL show the proposed diff against the recorded base, including new non-ignored files. It SHALL identify the sealed commit for that diff and record local check outcomes by commit after running the checks in a fresh checkout of that commit. Candidate dependency preparation and checks SHALL execute with an allowlisted environment in a sandbox that blocks access to the host network and private host files.

#### Scenario: Review a candidate that adds a new file
- **WHEN** the user reviews a candidate after an agent creates a non-ignored file
- **THEN** the diff includes the new file and the sealed commit contains its reviewed content

#### Scenario: Change a checked candidate
- **WHEN** candidate content changes after verification
- **THEN** applying those changes requires reviewing and checking the new revision

#### Scenario: Candidate sandbox is unavailable
- **WHEN** the user verifies a sealed candidate and Harpy cannot start the sandbox
- **THEN** verification fails without executing candidate code on the host

### Requirement: Apply a checked candidate by explicit confirmation
The terminal workspace SHALL require explicit confirmation to fast-forward the recorded target branch to a sealed candidate commit. It SHALL check that isolated local verification passed for the exact commit and recheck the destination and candidate at apply time.

#### Scenario: Apply the checked commit
- **WHEN** the candidate still matches the sealed commit, its checks passed, and the recorded destination is clean and still at the recorded base
- **THEN** confirming Apply fast-forwards the target to that exact commit

#### Scenario: Verification or destination is stale
- **WHEN** required candidate checks have failed, the candidate no longer matches the reviewed revision, or the destination has changed or has local edits
- **THEN** Harpy leaves the destination unchanged and retains the candidate for review

#### Scenario: Reconcile an interrupted apply
- **WHEN** Harpy restarts after the recorded target reached the sealed commit and before the successful apply was recorded
- **THEN** Harpy can reconcile that the exact commit was applied without repeating the Git mutation

### Requirement: Release obsolete candidate seals
The terminal workspace SHALL remove seals superseded by a new review and remove the remaining seals after applying or discarding the candidate. It SHALL require explicit confirmation to discard a candidate worktree.

#### Scenario: Discard a reviewed candidate
- **WHEN** the user confirms discard of an unapplied candidate
- **THEN** Harpy removes the candidate worktree, candidate record, and Harpy seal refs associated with that candidate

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

### Requirement: Render agent replies and open chat links

The terminal workspace SHALL render Markdown replies with styled headings,
lists, code, quotes and links. Links SHALL be distinguishable and available
through mouse or keyboard without requiring terminal-specific hyperlink support.

#### Scenario: Open a web link

- **WHEN** the user activates an HTTP or HTTPS link in an agent reply
- **THEN** Harpy sends the URL to the platform's default browser

#### Scenario: Follow a source reference

- **WHEN** the user activates a file link from an agent reply
- **THEN** Harpy previews the file within the candidate or source workspace and starts at the referenced line if supplied

#### Scenario: A reply contains an unsupported or unsafe destination

- **WHEN** a link uses an unsupported URI scheme or resolves outside the workspace
- **THEN** Harpy does not launch an application or read the file

### Requirement: Control project skills and MCP connections

The terminal workspace SHALL offer a keyboard- and mouse-accessible
project panel for enabling and disabling bundled and discovered project
skills and MCP servers. It SHALL persist preferences per source project
and apply them to subsequent agent turns. The panel SHALL group skills and MCP
servers and show a brief purpose for each entry.

#### Scenario: Enable a project integration

- **WHEN** the operator enables a discovered project skill or MCP server
- **THEN** Harpy supplies it to the next supported provider turn and preserves the preference across restarts

#### Scenario: Disable an integration after an agent turn

- **WHEN** the enabled integration set changes
- **THEN** Harpy starts the next provider conversation with the new set and retains the candidate checkout

#### Scenario: An opted-in project integration changes

- **WHEN** the instructions of an enabled project skill or the accepted configuration of an enabled project MCP server changes
- **THEN** Harpy requires opting in to the updated integration before supplying it to a provider

### Requirement: Run explicit development stages in one candidate
The workspace SHALL offer brainstorming, planning, implementation, and
review stages. An explicit stage SHALL select its enabled bundled workflow
for that turn and preserve the project preference for subsequent chat.
Planning SHALL direct the agent to produce specs and verifiable task steps.
Implementation SHALL direct the agent to review, correct, and verify the
change in slices.

#### Scenario: Continue after planning
- **WHEN** the operator starts implementation after planning without switching sessions or changing integrations
- **THEN** the implementation turn uses the candidate and provider conversation from planning

#### Scenario: Inspect a change
- **WHEN** the operator starts brainstorming or standalone review with Codex
- **THEN** Harpy requests read-only workspace access and disables project MCP servers for that turn

#### Scenario: A stage skill is disabled
- **WHEN** the operator starts a stage whose primary workflow is disabled
- **THEN** Harpy reports the disabled workflow and starts no provider turn
