## MODIFIED Requirements

### Requirement: Identify interactive startup with the Harpy mark
When launched without arguments in a terminal, the package CLI SHALL display the largest version of the supplied Harpy artwork that fits the terminal's rows and columns. It SHALL fall back to the wordmark when neither rendering fits and show a short hint for opening full help.

#### Scenario: Start in a wide terminal
- **WHEN** the original artwork and startup hint fit the terminal
- **THEN** the CLI displays the supplied artwork with its drawing characters and alignment preserved

#### Scenario: Start in a smaller terminal
- **WHEN** the original artwork does not fit but the compact rendering fits
- **THEN** the CLI displays the compact rendering derived from the supplied art

#### Scenario: Start in a narrow terminal
- **WHEN** neither rendering fits
- **THEN** the CLI displays the compact wordmark

#### Scenario: Run a command or redirect output
- **WHEN** a user runs a subcommand or redirects standard output
- **THEN** the CLI omits the startup mark
