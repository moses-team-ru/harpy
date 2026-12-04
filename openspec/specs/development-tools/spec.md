# Development Tools

## Purpose

Expose scoped inspection and managed workspace controls to local development clients.

## Requirements

### Requirement: Expose scoped development inspection through MCP
The standalone development MCP adapter SHALL expose registered inspection
tools for the selected workspace.

#### Scenario: Inspect a selected project
- **WHEN** an MCP client invokes project inspection for the selected workspace
- **THEN** it receives the same project facts and diagnostic codes as the inspection CLI

#### Scenario: Request another workspace
- **WHEN** a tool request resolves to a path outside the selected workspace
- **THEN** the server rejects the request without reading the requested content

#### Scenario: Start a normal deployed application
- **WHEN** Harpy serves an application without starting the development adapter
- **THEN** the application's HTTP routes expose no development inspection tools

### Requirement: Discover enabled Harpy workflows
The development MCP adapter SHALL return the bundled workflow content
available from `harpy skill`. Managed project sessions SHALL expose only
their enabled bundled workflows.

#### Scenario: Request an enabled bundled workflow
- **WHEN** a client requests a workflow listed by `harpy_skill`
- **THEN** the tool returns the same workflow content as the CLI

#### Scenario: Disable code review for a project
- **WHEN** the managed development MCP server starts with the code-review workflow disabled
- **THEN** it omits the workflow and the `harpy_review` prompt from discovery and rejects direct requests for them

### Requirement: Manage project work during an active agent turn

A managed development MCP session SHALL scope workspace operations to the
source project and the candidate for the active agent turn. A writable
turn SHALL support reading the board and atomically creating or updating
cards, including their stage and Markdown spec link. A read-only turn
SHALL allow inspection only.

#### Scenario: Save cards from a draft specification
- **WHEN** an agent submits valid card updates with a Markdown path in the project or current candidate
- **THEN** the source board shows the saved cards and the tool returns their IDs and whether their specs exist in the source checkout

#### Scenario: A retry or invalid batch
- **WHEN** an agent retries the same card creation or submits a batch containing an invalid card
- **THEN** a retry reuses the matching card and an invalid batch leaves the board unchanged

### Requirement: Require operator confirmation for privileged workspace actions

Managed sessions SHALL present requested integration changes, skill
selection, and candidate review, verification, application, or discard for
approval in the owning workspace. Approval SHALL be bound to the displayed
request and its current target. Candidate actions SHALL preserve their
verification and confirmation requirements.

#### Scenario: Review an integration request
- **WHEN** an agent requests an integration toggle during a writable turn
- **THEN** the current setting stays in effect until the operator approves the request
- **AND** a changed integration needs a new request

#### Scenario: A turn ends
- **WHEN** an agent turn finishes or is stopped
- **THEN** its managed workspace connection cannot execute further operations
