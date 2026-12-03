## ADDED Requirements

### Requirement: Preview resource generation
The resource generator SHALL provide a machine-readable list of planned file changes without writing them. It SHALL report conflicting existing files before applying a plan.

#### Scenario: Preview a resource
- **WHEN** a developer or agent requests a generation preview for the ticket resource
- **THEN** the output identifies the proposed migration, application code, HTTP endpoint, view, test files, and OpenSpec draft
- **AND** the project files are unchanged

#### Scenario: A generated path contains custom changes
- **WHEN** a generation plan encounters a destination with different content
- **THEN** generation reports the conflict and leaves all project files unchanged

#### Scenario: Run generation twice with identical input
- **WHEN** the same resource is generated again and all destinations match
- **THEN** generation reports that there are no changes

### Requirement: Generate a verifiable read-only resource
The first resource template SHALL generate editable source for a SQLite-backed read operation and its HTTP and HTML interfaces. Both interfaces SHALL enforce the same access policy.

#### Scenario: Inspect the generated ticket list
- **WHEN** a test identity views or requests its tickets in the generated project
- **THEN** both interfaces return only tickets visible to that identity
- **AND** the HTML view escapes text supplied in ticket fields

#### Scenario: Verify the feature in a disposable database
- **WHEN** a developer runs the generated checks in a clean checkout
- **THEN** the checks build an isolated SQLite database from synthetic fixtures and verify allowed and denied reads through both interfaces
