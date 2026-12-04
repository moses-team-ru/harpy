# Dart database connections and transactions

[Documentation](README.md) · [Terminal database inspector](database-inspector.md) ·
[ORM and migrations](orm.md)

[Supported databases](#supported-databases) · [Quick start](#quick-start) ·
[Transactions](#transactions) · [In-memory tests](#in-memory-databases)

## Supported databases

| Adapter | Operations through `Database.connect` |
| --- | --- |
| SQLite | File and in-memory databases, SQL queries, and transactions. |
| PostgreSQL | SQL queries and transactions. |
| MySQL | SQL queries and transactions. |
| MongoDB | Collection reads and writes with document filters. |
| Redis | Single-response Redis commands. |

PostgreSQL and MySQL verify server certificates by default. For local
development without TLS, use PostgreSQL `sslMode: disable` or MySQL
`useSSL: false` only when the local instance supports that mode. MongoDB
and Redis do not expose transactions through this interface.

## Quick start

```dart
import 'package:harpy/harpy.dart';

Future<void> main() async {
  final db = await Database.connect({'type': 'sqlite', 'path': 'app.db'});
  try {
    await db.query('''
      CREATE TABLE IF NOT EXISTS tickets (
        id INTEGER PRIMARY KEY,
        title TEXT NOT NULL
      )
    ''');
    await db.query('INSERT INTO tickets (title) VALUES (?)', ['Review the queue']);
    final result = await db.query('SELECT id, title FROM tickets');
    for (final row in result.rows) {
      print(row['title']);
    }
  } finally {
    await db.close();
  }
}
```

Use `app.connectToDatabase(config)` to attach the connection to a Harpy
application. Read the connection from `app.database` and close it with the
application lifecycle. For SQLite-specific parameters, see the
[SQLite adapter guide](sqlite_adapter.md).

MongoDB and Redis use the same query entry point, with parameters interpreted
by each adapter:

```dart
await mongoDb.query('SELECT * FROM tickets WHERE ?', [
  {'tenant': 'alpha'},
]);
await redisDb.query('SET', ['ticket:7', 'closed']);
final state = (await redisDb.query('GET', ['ticket:7'])).firstRow?['value'];
```

## Transactions

Pass all related updates to the same transaction. An exception rolls back
the group. Use parameter binding for input values.

```dart
await db.transaction((transaction) async {
  await transaction.execute(
    'INSERT INTO tickets (title) VALUES (?)',
    ['Triage requests'],
  );
  await transaction.execute(
    'INSERT INTO tickets (title) VALUES (?)',
    ['Review escalation notes'],
  );
});
```

For manual control, `beginTransaction()` returns a nullable transaction.
Use `commit()` or `rollback()` on the returned transaction.

## In-memory databases

Use a fresh `:memory:` connection for each test. Create the schema and rows
before making assertions, then close the connection in teardown. See the
[runnable SQLite example](../example/sqlite_example.dart) and the
[HTTP test guide](harpy_framework.md#testing) for complete examples.
