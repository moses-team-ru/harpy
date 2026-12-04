## ADDED Requirements

### Requirement: Inspect declared project structure without starting the application
The CLI SHALL provide a read-only inspection command that returns versioned JSON for declared routes, migrations, and verification commands. It SHALL indicate when information is unavailable offline.

#### Scenario: Inspect a project with a broken entry point
- **WHEN** an agent inspects a project whose Dart entry point cannot start
- **THEN** the CLI reports available project declarations and diagnostics without running the entry point

#### Scenario: Routes are registered dynamically
- **WHEN** offline metadata cannot account for a route or category of routes
- **THEN** the output marks that information as unavailable or partial

#### Scenario: The project contains secrets
- **WHEN** inspection runs in a project with environment variables or credential files
- **THEN** the inspection output omits secret values, connection credentials, and database records
