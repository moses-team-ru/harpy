# Make SQLite Migrations Atomic

## Why

The migration manager runs each schema callback and records its version in separate operations. If either operation fails after a schema change, the schema and migration history can disagree and a retry may fail.

## What Changes

- Commit SQLite schema updates and their migration history entries together, per version.
- Apply the same transaction boundary when rolling a version back.
- Surface migration history read failures during migration operations.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `persistence` defines consistency and retry behavior for SQLite migrations.

## Impact

Affects `MigrationManager`, the execution target used by `SchemaBuilder`, and SQLite transaction handling. Existing migration versions and `_harpy_migrations` rows keep their format. Atomicity covers database statements routed through the supplied schema builder.
