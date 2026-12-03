## ADDED Requirements

### Requirement: Commit SQLite migration changes and history atomically
For each SQLite migration version, the manager SHALL commit the schema callback's database changes and the corresponding insert or delete in the migration history in one transaction.

#### Scenario: Applying a migration fails
- **WHEN** an SQLite migration fails after changing the database but before its transaction commits
- **THEN** changes made through the schema builder are rolled back and the history does not record the failed version
- **AND** previously committed versions remain applied

#### Scenario: Rolling back a migration fails
- **WHEN** an SQLite rollback callback or its history update fails before commit
- **THEN** the database changes from that rollback are undone and its version remains recorded as applied

#### Scenario: Retry a failed apply
- **WHEN** a migration is rerun after its failed apply was rolled back
- **THEN** it starts with the schema and migration history that existed before that version began

### Requirement: Read migration history before changing the schema
Before applying or rolling back migrations, the manager SHALL obtain the applied versions from the initialized history table or report the read failure.

#### Scenario: Migration history is unreadable
- **WHEN** the manager cannot read the history table during a migration operation
- **THEN** the operation fails without running migration callbacks
