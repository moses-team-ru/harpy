# Server and Configuration

## Purpose

Define application configuration sources and the lifecycle of a Harpy-managed server.

## Requirements

### Requirement: Load configuration sources
Configuration SHALL support environment variables, JSON files, and programmatically supplied maps. Environment values SHALL override corresponding file or map values.

#### Scenario: Override a nested JSON value
- **GIVEN** a JSON configuration contains `database.host`
- **WHEN** the process supplies `DATABASE_HOST`
- **THEN** the value read through `database.host` is the environment value

### Requirement: Start a managed HTTP server
`Harpy.listen` and `Harpy.serve` SHALL use explicit host and port arguments first, then configured values, then `localhost` and port `8080`. `listen` SHALL reject a port outside 1 through 65535. `serve` SHALL return the bound server and accept port zero for automatic port assignment. Harpy SHALL allow at most one pending or running server per application instance.

#### Scenario: Override the configured port
- **WHEN** an application calls `listen` with a valid explicit port and a different configured port
- **THEN** Harpy binds to the explicit port

#### Scenario: Reject a second start
- **GIVEN** a start through either public entry point is pending or running
- **WHEN** the same application calls either public start method again
- **THEN** Harpy raises a state error

#### Scenario: Retry after a bind failure
- **WHEN** the requested socket cannot be bound
- **THEN** the original start fails and a later start may try another bind

### Requirement: Close a managed server
`Harpy.close` SHALL stop the scheduler, close the server managed by `listen` or `serve`, and disconnect the application's database. Calls made during a bind SHALL wait for the result and close any resulting server.

#### Scenario: Close a running application
- **WHEN** a running application completes `close`
- **THEN** `isRunning` is false, the server releases its socket, and the application's database reference is cleared

#### Scenario: Close an application during startup
- **GIVEN** a server start is pending
- **WHEN** the application completes `close`
- **THEN** no server from that startup remains running
