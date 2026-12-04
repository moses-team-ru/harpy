# Development Tools

## Purpose

Expose read-only project inspection to local development clients within the selected workspace.

## Requirements

### Requirement: Expose scoped development inspection through MCP
The local development MCP adapter SHALL expose only registered inspection tools for an explicitly selected workspace.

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
