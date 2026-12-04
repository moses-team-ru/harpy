## ADDED Requirements

### Requirement: Record generated baselines and preview upgrades

Harpy SHALL record resource declaration and template versions plus generated
base file digests. It SHALL retain versioned recipe inputs throughout the
compatibility window. Given a target recipe version, Harpy SHALL preview
three-way changes using the prior generated base, current project files and
target output. Files without provenance SHALL require explicit adoption of
a matching baseline or a reviewed conflict resolution.

#### Scenario: An existing resource has customized files

- **WHEN** a developer previews an upgrade for a customized scaffold
- **THEN** Harpy identifies clean updates and conflicts without changing the project
- **AND** the preview includes the source and destination recipe versions

### Requirement: Apply upgrades without overwriting unreviewed work

Harpy SHALL write only verified clean changes or explicitly reviewed conflict
resolutions. It SHALL recheck the expected contents immediately before
application and preserve user-authored files. The upgrade SHALL emit a
report and enough information for review and rollback before database
migration. It SHALL NOT execute a database migration.

#### Scenario: A file changes after upgrade preview

- **WHEN** the file contents differ from the preview's expected base
- **THEN** Harpy stops and reports the affected path for review
- **AND** the changed contents are preserved

#### Scenario: An upgrade includes a migration

- **WHEN** a developer applies an approved template upgrade that emits migration source
- **THEN** Harpy reports the migration artifact and required follow-up separately
- **AND** the database is unchanged
