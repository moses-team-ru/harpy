## MODIFIED Requirements

### Requirement: Identify interactive startup with the Harpy mark
When launched without arguments in an interactive terminal, the package CLI SHALL open a full-screen workspace and display the largest version of the supplied Harpy artwork that fits its welcome panel. It SHALL fall back to the wordmark when the artwork is too large and display keyboard help in the footer.

#### Scenario: Start in a wide terminal
- **WHEN** the terminal can display the expanded workspace layout
- **THEN** it shows project and file navigation, a central welcome and task composer, a Git or database inspector, and a status footer

#### Scenario: Start in a smaller terminal
- **WHEN** the original artwork does not fit the welcome panel but a compact version does
- **THEN** the CLI displays a compact rendering derived from the supplied art

#### Scenario: Start in a narrow terminal
- **WHEN** neither artwork rendering fits
- **THEN** the CLI uses the wordmark and keeps the primary workspace views accessible by keyboard

#### Scenario: Run a command or redirect output
- **WHEN** a user runs a subcommand or redirects standard output
- **THEN** the CLI omits the full-screen workspace and startup mark

## ADDED Requirements

### Requirement: Restore the terminal after workspace exit
The terminal workspace SHALL restore the terminal screen and input modes when it exits normally.

#### Scenario: Exit with the keyboard
- **WHEN** the user exits the full-screen workspace with a quit command or shortcut
- **THEN** the original terminal screen and input modes are restored
