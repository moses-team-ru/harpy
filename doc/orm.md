# Dart ORM, queries, and migrations

[Documentation](README.md) · [Database connections](database.md) · [SQLite adapter](sqlite_adapter.md)

[Models and repositories](#models-and-repositories) ·
[Query builder](#basic-queries) · [Migrations](#applying-and-rolling-back-migrations)

## Models and repositories

A model maps attributes to table columns. Mix in `ActiveRecord` to save or
delete a model instance. A repository supplies a constructor, table name,
and connection for loading and updating models.

```dart
import 'package:harpy/harpy.dart';

class Ticket extends Model with ActiveRecord {
  @override
  String get tableName => 'tickets';

  String? get title => get<String>('title');
}

class Tickets with Repository<Ticket> {
  Tickets(this.connection);

  @override
  final DatabaseConnection connection;

  @override
  final String tableName = 'tickets';

  @override
  Ticket Function() get modelConstructor => Ticket.new;
}

Future<void> main() async {
  final database = await Database.connect({'type': 'sqlite', 'path': ':memory:'});
  try {
    await database.query(
      'CREATE TABLE tickets (id INTEGER PRIMARY KEY, title TEXT NOT NULL)',
    );
    final tickets = Tickets(database.connection);
    final created = await tickets.create({'title': 'Review the queue'});
    final ticket = await tickets.findOrFail(created.id!);

    ticket.setAttribute('title', 'Review the open queue');
    await ticket.save();
  } finally {
    await database.close();
  }
}
```

Use a repository's `find`, `findOrFail`, `updateById`, and `deleteById`
for primary-key operations. For a standalone `QueryBuilder<T>`, register
the model with `ModelRegistry.register<Ticket>(Ticket.new)` for a concrete `Ticket` type,
or pass a `modelConstructor` to the builder.

See the [ORM examples](examples.md) for relationships and eager loading.

## Basic queries

Call `query()` for a fresh builder. A repository query returns instances
of the repository's model type.

```dart
final matches = await tickets
    .query()
    .whereIn('title', ['Review the open queue', 'Triage requests'])
    .orderBy('title')
    .limit(10)
    .get();

final count = await tickets.query().count();
```

Pass untrusted values as query parameters. Keep table names, column
names, and SQL operators in code or validate them against an allowlist.

## Applying and rolling back migrations

Register migrations in order before opening the service to traffic.
SQLite commits each migration's schema changes and history entry together.
Use the supplied `SchemaBuilder` in callbacks so those statements join the
same transaction.

```dart
final database = await Database.connect({'type': 'sqlite', 'path': 'app.db'});
try {
  final manager = MigrationManager(database.connection)
    ..addMigration(Migration(
      version: '001',
      description: 'Create tickets table',
      up: (schema) => schema.createTable('tickets', (table) {
        table.id();
        table.string('title', nullable: false);
      }),
      down: (schema) => schema.dropTable('tickets'),
    ));

  await manager.migrate();
  // To reverse the most recently applied migration, call manager.rollback().
} finally {
  await database.close();
}
```

Coordinate migration access across processes. For an existing PostgreSQL
database, capture and compare [schema snapshots](database-inspector.md#postgresql-schema-snapshots)
before planning schema changes.
