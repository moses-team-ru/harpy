# Read-only resource scaffolding

From a Dart project root, create a declaration such as `tickets.json`.
The first template supports one to eight text fields and supplies integer
`id` and text `tenant_id` columns. Names use lowercase ASCII letters,
digits, and underscores and start with a letter.

```json
{"name":"tickets","fields":["title","summary"]}
```

```sh
harpy resource plan tickets.json
harpy resource apply tickets.json
dart test test/resources/tickets_test.dart
```

Both resource commands return JSON with the destinations, intended actions,
and content hashes. Plan reads the declaration and destinations without
writing files. Apply creates missing files only after checking the entire
plan for conflicts. Existing files with different content and symbolic
links are conflicts. An identical rerun reports `unchanged` for every file.

The scaffold generates an editable SQLite migration, a tenant-scoped read
service, JSON and HTML routes, an escaped HTML table, a two-tenant HTTP
test, and an OpenSpec draft. The `declarations` object contains route and
migration entries that you can append to the corresponding lists in
`harpy.project.json` after wiring the resource.

Register `resourceMigration` with your migration manager. Then call
`mountResource` with the app, database, and a resolver that returns the
tenant from your application's verified identity. Return `null` for an
unauthorized caller. The generated test uses synthetic identities in a
disposable database. In the application, wire the resolver to your
authenticated session or token.
