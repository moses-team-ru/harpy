## Context

The public database manager currently connects to SQLite. Internal driver code can inform the PostgreSQL work. Schema inspection has a smaller permission surface than application queries or migrations.

## Decisions

Use a dedicated credential with only the permissions needed to inspect the selected catalog metadata. Run with a read-only transaction and a bounded timeout. Use the database catalog rather than sampling business rows. Normalize ordering before serializing the snapshot. Mark metadata that the role cannot see as partial when the tool has evidence that requested objects or schemas were inaccessible. Compare snapshots locally. Classify removals, renames, and type changes conservatively. Report potential data loss without generating executable migration commands. Validate against a disposable PostgreSQL database with representative indexes, composite keys, and foreign keys before using external databases.
