# Inspect databases in the Harpy terminal

[Documentation](README.md) · [Workspace guide](workspace.md) · [Database adapters](database.md)

## Terminal database inspector

Open **Database** in the terminal workspace. Use the arrow keys and Enter
or click an entry to open a connection and choose a table, view, collection,
or key in the right pane. The main pane shows an editable query above its
results. Press Enter to run the query, use the arrow keys to scroll rows, and
press Ctrl-Left or Ctrl-Right to scroll columns. Shift-Tab returns focus to
the database navigator. SQLite files opened from **Project** also open in
the database inspector.

Opening a SQL relation expands its column names and types in the navigator.
Open the same relation again to collapse it. Press Tab in a SQL query to
complete table, view, or column names. Column suggestions use the selected
relation or the relation in the query's `FROM` clause.

- **Open SQLite file…** accepts an absolute path or a path relative to the
  project, including a file outside the workspace. The file must already
  exist. SQLite files in the workspace also appear automatically.
- **Connect PostgreSQL…** accepts the name of an environment variable that
  holds the connection URI. Export the variable before launching Harpy,
  then enter `/connect postgres HARPY_DATABASE_URL` or choose the connection
  action in the pane. The URI format is
  `postgresql://user@host:5432/database?sslmode=verify-full`. Use
  `sslmode=disable` for a development server on loopback when required.
  Supply any credentials through your environment or secret manager.
- **Connect MySQL…** reads table and view names from the selected database.
  Use `mysqls://user@host:3306/database` for MySQL 8 accounts with
  `caching_sha2_password` and a trusted server certificate. The
  `mysql://user@host:3306/database` form uses plain TCP.
- **Connect MongoDB…** reads visible collection and view names. It accepts
  `mongodb://` and `mongodb+srv://` connection URIs.
- **Connect Redis…** shows the version, selected database, key count, and a
  sample of keys from the first SCAN page.
  Use `redis://host:6379/0` or `rediss://host:6380/0` for TLS.
- Harpy keeps successful connection references per workspace. It stores
  SQLite paths and environment variable names for network connections.
  Use `/forget-db <path|ENV>` to remove a reference.

### Containers

Choose a connection action and select **Find Docker ports** or press Ctrl-L.
Click a container or select it with the arrow keys and press Enter. Harpy
uses the published host address and port from the local Docker context.
Redis database 0 and MongoDB database `test` can open directly when the
server accepts unauthenticated connections.

For credentials, TLS settings, or a different database, enter the name of a
variable with a single-host URI. Harpy takes the host and port from the
selected container and the other settings from the URI. Harpy keeps the
Docker endpoint in memory while its inspector is open. For a remote Docker context,
connect using a URI with its reachable host address. For SQLite in a
container, open the host path of the bind-mounted database file.

### Read-only queries

- **SQLite, PostgreSQL, MySQL** accept a single `SELECT` against an object
  from the navigator. Choose columns or `*`, and optionally add one
  `WHERE` comparison against a literal and an `ORDER BY`. For example,
  `SELECT id, title FROM tickets WHERE status = 'open' ORDER BY id DESC`.
- **MongoDB** reads the selected collection. Enter a JSON equality filter
  such as `{"status":"open"}`, or use `{}` to preview documents.
- **Redis** accepts `GET key`. Use a JSON string for keys containing spaces.
  Harpy shows key type and up to 256 bytes of a string value.

SQL and MongoDB previews load up to 50 rows per page. Use Page Down and Page
Up to move between pages. For stable SQL page order, use `ORDER BY` on a
unique column. PostgreSQL and MySQL use
read-only transactions. SQLite uses a read-only handle and shows Harpy
migration versions when it opens. Use a database account with read-only
permissions for inspection.

## PostgreSQL schema snapshots

Use a dedicated PostgreSQL role with `USAGE` on the schemas you want to
inspect and `SELECT` on the relations whose metadata it should see. Put the
URI in an environment variable and pass the variable name to Harpy.

```sh
harpy schema inspect HARPY_SCHEMA_DSN app reporting > baseline.json
harpy schema inspect HARPY_SCHEMA_DSN app reporting > proposed.json
harpy schema compare baseline.json proposed.json
```

Capture the proposed snapshot against a separate candidate database or after
applying the proposed changes to a disposable copy. The framework also exports
`inspectPostgresSchema` and `comparePostgresSchemas` for Dart callers.

The JSON snapshot includes relation kinds, column types and nullability,
ordered primary and foreign key columns, and index metadata. Inspection
reads the PostgreSQL catalog in a read-only, repeatable-read transaction.
It uses verified TLS by default. For local development,
`sslmode=disable` is accepted on loopback. The snapshot and errors omit the
connection URI.

A schema is `unavailable` without `USAGE`, and `partial` when some relation
metadata is withheld. Foreign key targets outside the requested and visible
schemas are omitted. Comparison lists incomplete schemas and avoids guessing
that a missing relation was dropped. It flags removed columns and changes
such as type narrowing for review. Compare runs offline and emits change
records without executing SQL.

For a reproducible check, load
[`baseline.sql`](../test/fixtures/postgres_schema/baseline.sql) into a
disposable PostgreSQL database. It creates a restricted reader and synthetic
tables with a composite primary key, a foreign key, and an index. Set
`HARPY_TEST_POSTGRES_SCHEMA_DSN` to the fixture reader's URI and run
`dart test test/database/postgres_schema_test.dart`. Capture a baseline,
apply [`proposed.sql`](../test/fixtures/postgres_schema/proposed.sql) to the
same disposable database as its owner, and capture a proposed snapshot.
The report should flag removal of `obsolete` and narrowing of `title`.
