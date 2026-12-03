## ADDED Requirements

### Requirement: Preserve versioned task and evidence semantics

Harpy SHALL version the task manifest, resolved plan and evidence formats
independently. Additive optional output fields SHALL preserve the meaning
of existing fields. Breaking behavior SHALL require a new format version.
Readers SHALL reject unsupported versions with a stable diagnostic. An
old reviewed manifest and its evidence SHALL remain attributable to their
original format version, base revision and digests.

#### Scenario: A new Harpy version reads an old verdict

- **WHEN** a user opens evidence pinned to an earlier supported format
- **THEN** Harpy presents the verdict as recorded under that version
- **AND** it does not derive a new verdict by interpreting the evidence as a later format

### Requirement: Migrate manifests offline with explicit review

Harpy SHALL provide deterministic offline preview and explicit application
of manifest migrations from supported previous versions. Harpy SHALL
support migration and readback for the previous stable format through a
framework major release. A migrated manifest SHALL be revalidated and
reviewed as a new baseline before execution. Migration SHALL preserve
unknown or irreconcilable data for human review instead of silently discarding it.

#### Scenario: A project migrates a version 1 manifest

- **WHEN** a user previews and applies an available version 1 to version 2 migration
- **THEN** Harpy shows a reviewable diff and requires explicit application
- **AND** the previously reviewed version 1 manifest and evidence retain their original revision and digest
