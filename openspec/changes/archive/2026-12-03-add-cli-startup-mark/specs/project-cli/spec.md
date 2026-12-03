## ADDED Requirements

### Requirement: Identify interactive startup with the Harpy mark
When launched without arguments in a terminal, the package CLI SHALL display the Harpy mark. It SHALL use a compact wordmark when the terminal is too narrow for the illustration.

#### Scenario: Start in a wide terminal
- **WHEN** a user invokes the CLI without arguments in a terminal wide enough for the mark
- **THEN** the CLI displays the harpy illustration and wordmark before the startup content

#### Scenario: Start in a narrow terminal
- **WHEN** a user invokes the CLI without arguments in a narrow terminal
- **THEN** the CLI displays the compact wordmark instead of a wrapped illustration

#### Scenario: Run a command or redirect output
- **WHEN** a user runs a subcommand or redirects standard output
- **THEN** the CLI omits the startup mark
