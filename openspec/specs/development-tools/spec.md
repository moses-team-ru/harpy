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
