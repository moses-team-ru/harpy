# Persistence

## Purpose

Define database connectivity, model construction, and schema migration behavior.

## Requirements

### Requirement: Connect to SQLite
`Database.connect` SHALL open a SQLite database when its configuration type is `sqlite`. The default database path SHALL be `:memory:`.

#### Scenario: Connect without a path
- **WHEN** an application connects with type `sqlite` and no path
- **THEN** it receives a connection to an in-memory database

#### Scenario: Execute a parameterized query
- **WHEN** the application calls `Database.query` with a SQLite statement and bound values
- **THEN** the connection executes the statement using the supplied parameters

### Requirement: Construct registered models
The model registry SHALL construct models through the constructor registered for their type.

#### Scenario: Hydrate a registered model
- **WHEN** the application passes a map to `ModelRegistry.fromJson` for a registered type
- **THEN** the registry constructs that type and loads the map into its attributes

#### Scenario: Construct an unregistered model
- **WHEN** the application requests construction of an unregistered type
- **THEN** the registry raises `ModelNotRegisteredException`

### Requirement: Bind query builder filter values
The query builder SHALL bind values passed to `where` as parameters when executing a SELECT.

#### Scenario: Fetch models by a filter value
- **WHEN** an application adds an equality filter with `where` and calls `get`
- **THEN** the builder sends the value as a bound parameter and maps each result row to a model

### Requirement: Apply pending migrations in version order
The migration manager SHALL run pending migrations in lexicographic version order and record each version after its `up` callback completes successfully.

#### Scenario: Migrate a second time
- **GIVEN** all registered migrations have been recorded as applied
- **WHEN** the manager runs migrations again
- **THEN** it returns an empty list without running their `up` callbacks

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
