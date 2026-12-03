## ADDED Requirements

### Requirement: Inspect PostgreSQL schema metadata with read-only access
The inspection command SHALL return structured metadata for configured PostgreSQL schemas without reading application row data or changing the database.

#### Scenario: Inspect a database with related tables
- **WHEN** a caller inspects a configured schema with an authorized read-only credential
- **THEN** the snapshot includes visible tables, columns, primary keys, foreign keys, and indexes
- **AND** the database remains unchanged

#### Scenario: The configured schema cannot be inspected
- **WHEN** the configured schema is inaccessible
- **THEN** the command reports that the requested metadata is unavailable without printing the connection credentials

### Requirement: Compare schema snapshots for review
The snapshot comparison SHALL report the difference without executing SQL against a database.

#### Scenario: A column is removed
- **WHEN** the proposed snapshot omits a column present in the baseline
- **THEN** the report flags a potential data-loss change
