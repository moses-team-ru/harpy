## MODIFIED Requirements

### Requirement: Show activity during development turns
Harpy SHALL show a single activity row throughout a turn with a supported
development profile. The row SHALL show the current operation when the
provider reports it and clear when the turn terminates. Harpy SHALL display
provider failures in the conversation and keep routine successful command
statuses in the activity row.

#### Scenario: A delayed development reply
- **WHEN** a submitted turn has yet to produce a reply
- **THEN** the composer displays the submitted text and an activity row
- **AND** the row stays visible until the turn ends

#### Scenario: A provider sends an update before a command
- **WHEN** a provider sends an interim reply and starts a command
- **THEN** the chat displays the reply and the activity row shows the command phase
- **AND** the row clears only after the turn ends

#### Scenario: A provider rejects a turn
- **WHEN** a provider sends an error or exits before producing a reply
- **THEN** Harpy displays the failure in the conversation and clears the activity row when the turn ends

## ADDED Requirements

### Requirement: Provide specialized Harpy workflows
Harpy SHALL bundle workflows for setup, resources, data, and checks. It
SHALL let the user select a workflow in the workspace and retain that
selection across restarts. The composer SHALL supply the selected workflow
to the active profile. The shell and local development MCP SHALL expose the
same built-in references.

#### Scenario: Run a resource task after reopening the workspace
- **WHEN** the user selects the resource workflow, restarts Harpy, and submits a task
- **THEN** Harpy includes the resource workflow in the provider context
