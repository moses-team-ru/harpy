## ADDED Requirements

### Requirement: Report and scaffold the package release version
The package CLI SHALL report the Harpy package version and generate a Harpy dependency constraint whose lower bound matches that version.

#### Scenario: Compare CLI and generated dependency versions
- **WHEN** a developer runs `harpy version` and then creates a project with the same tool
- **THEN** the reported framework version and the generated dependency's lower bound match the tool's package manifest

### Requirement: Run a generated application
The generated project CLI SHALL start the generated application with `serve` and return its exit status when the application stops.

#### Scenario: Start the generated project
- **WHEN** a developer resolves dependencies and runs the generated `serve` command
- **THEN** the application starts and its `/health` route returns HTTP 200 with the JSON status `healthy`

#### Scenario: Application startup fails
- **WHEN** the generated application's process exits with a nonzero status
- **THEN** the generated `serve` command returns the same status
