# Change or inspect Harpy data

1. Identify the configured database adapter and the application's migration
   registration before designing the change. Use the Database panel for
   read-only SQLite or PostgreSQL schema inspection when available.
2. Create an ordered `Migration` with a stable version and an `up` operation.
   Add a `down` operation when rollback can preserve the required data.
   Register migrations through the application's existing `MigrationManager`
   setup and keep applied versions stable.
3. Parameterize record queries and use the adapter's transaction API for
   related writes. Test upgrades against disposable data with the project's
   target adapter. Include an existing-data case when changing a schema.
4. Report any backfill, constraint, or rollback implications before applying
   a migration outside disposable storage. Use a read-only connection for
   diagnosing an existing database.
