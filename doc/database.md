# Database System

Harpy provides database connections, an ORM, and schema migrations.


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

## 🎯 Overview

### Supported Databases

| Database | Availability through `Database.connect` |
|----------|-----------------------------------------|
| SQLite | File and in-memory connections |
| PostgreSQL | SQL queries and transactions |
| MySQL | SQL queries and transactions |
| MongoDB | Collection reads and writes with explicit document filters |
| Redis | Single-response Redis commands |

Use the same `Database.connect` API to open each adapter. MongoDB accepts
`uri` or host, database, and authentication settings. Parameterized MongoDB
operations use documents in place of SQL expressions.

PostgreSQL verifies the server certificate by default. MySQL also defaults
to TLS with certificate validation. For development instances on loopback,
set PostgreSQL `sslMode` to `disable` or MySQL `useSSL` to `false` when
the instance and its authentication method support plaintext.

```dart
await mongoDb.query('SELECT * FROM tickets WHERE ?', [
  {'tenant': 'alpha'},
]);
await mongoDb.query('UPDATE tickets SET ? WHERE ?', [
  {'state': 'closed'},
  {'tenant': 'alpha', 'id': 7},
]);
await redisDb.query('SET', ['ticket:7', 'closed']);
final state = (await redisDb.query('GET', ['ticket:7'])).firstRow?['value'];
```

MongoDB and Redis report transactions as unavailable through this interface.
For Redis arguments that contain spaces, pass them through the parameter list.

### Key Features

- 🏗️ **ORM System** - Active Record and Repository patterns
- 🔄 **Migrations** - Database schema version control
- 🛡️ **ACID Transactions** - Full transaction support with rollback
- 🔒 **Security First** - Built-in SQL injection prevention
- 📊 **Query Builder** - Type-safe, fluent query construction
- 🧪 **Testing Support** - In-memory databases for testing

## 🚀 Quick Start

### Basic Database Connection

```dart
import 'package:harpy/harpy.dart';

void main() async {
  // Connect to SQLite
  final db = await Database.connect({
    'type': 'sqlite',
    'path': './app.db',
  });

  // Create table
  await db.query('''
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      email TEXT UNIQUE NOT NULL,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    )
  ''');

  // Insert data
  await db.query(
    'INSERT INTO users (name, email) VALUES (?, ?)',
    ['John Doe', 'john@example.com']
  );

  // Query data
  final result = await db.query('SELECT * FROM users');
  for (final row in result.rows) {
    print('User: ${row['name']} (${row['email']})');
  }

  await db.close();
}
```

### Using with Harpy Framework

```dart
import 'package:harpy/harpy.dart';

void main() async {
  final app = Harpy();
  await app.connectToDatabase({'type': 'sqlite', 'path': ':memory:'});
  final db = app.database!;

  app.get('/health', (req, res) async {
    final result = await db.query('SELECT 1 AS ready');
    return res.json(result.rows.single);
  });

  await app.listen(port: 3000);
}
```

## 🏗️ ORM System

### Model Definition

```dart
class User extends Model with ActiveRecord {
  @override
  String get tableName => 'users';

  // Properties with getters and setters
  String? get name => get<String>('name');
  set name(String? value) => setAttribute('name', value);

  String? get email => get<String>('email');
  set email(String? value) => setAttribute('email', value);

  DateTime? get createdAt => get<DateTime>('created_at');

  // Validation
  @override
  List<String> validate() {
    final errors = <String>[];
    if (name == null || name!.trim().isEmpty) {
      errors.add('Name is required');
    }
    if (email == null || !_isValidEmail(email!)) {
      errors.add('Valid email is required');
    }
    return errors;
  }

  bool _isValidEmail(String email) {
    return email.contains('@') && email.contains('.');
  }
}
```

### Active Record Pattern

```dart
void main() async {
  final db = await Database.connect({'type': 'sqlite', 'path': './app.db'});
  
  // Create and save a model
  final user = User()
    ..name = 'Jane Doe'
    ..email = 'jane@example.com'
    ..connection = db;

  if (await user.save()) {
    print('User created with ID: ${user.id}');
  }

  // Find and update
  final foundUser = await User.find(1);
  if (foundUser != null) {
    foundUser.name = 'Jane Smith';
    await foundUser.save();
  }

  // Delete
  await foundUser?.delete();
}
```

### Repository Pattern

```dart
class UserRepository with Repository<User> {
  @override
  final DatabaseConnection connection;
  
  @override
  String get tableName => 'users';
  
  @override
  User Function() get modelConstructor => () => User();

  UserRepository(this.connection);

  // Custom queries
  Future<List<User>> findByEmail(String email) async {
    final result = await connection.execute(
      'SELECT * FROM users WHERE email = ?',
      [email]
    );
    return result.rows.map(_mapRowToModel).toList();
  }

  Future<List<User>> findActive() async {
    final result = await connection.execute(
      'SELECT * FROM users WHERE active = ?',
      [true]
    );
    return result.rows.map(_mapRowToModel).toList();
  }
}

// Usage
final userRepo = UserRepository(database);
final users = await userRepo.findByEmail('john@example.com');
```

## 🔄 Database Migrations

### Applying and Rolling Back Migrations

SQLite commits each migration's schema changes and history entry together.
Apply and rollback callbacks should issue database statements through the
provided `SchemaBuilder`. Operations on other connections and external
systems are outside the transaction. Coordinate access to a database when
running migrations from multiple processes.

```dart
final database = await Database.connect({'type': 'sqlite', 'path': 'app.db'});
try {
  final manager = MigrationManager(database.connection)
    ..addMigration(Migration(
      version: '001',
      description: 'Create users table',
      up: (schema) => schema.createTable('users', (table) {
        table.id();
        table.string('name', nullable: false);
      }),
      down: (schema) => schema.dropTable('users'),
    ));

  await manager.migrate();
  // To reverse the most recently applied migration, call manager.rollback().
} finally {
  await database.close();
}
```

## 🛡️ Transactions

### Manual Transaction Control

```dart
final transaction = await database.beginTransaction();
try {
  await transaction.execute(
    'INSERT INTO users (name, email) VALUES (?, ?)',
    ['Alice', 'alice@example.com']
  );
  
  await transaction.execute(
    'INSERT INTO orders (user_id, total) VALUES (?, ?)',
    [1, 99.99]
  );
  
  await transaction.commit();
  print('Transaction completed successfully');
} catch (e) {
  await transaction.rollback();
  print('Transaction rolled back due to error: $e');
}
```

### Automatic Transaction Management

```dart
await database.transaction((tx) async {
  // All operations in this block are part of the transaction
  await tx.execute('INSERT INTO users (name) VALUES (?)', ['Bob']);
  await tx.execute('UPDATE inventory SET stock = stock - 1 WHERE id = 1');
  
  // Automatically commits on success, rolls back on error
});
```

### Transaction with Models

```dart
await database.transaction((tx) async {
  final user = User()
    ..name = 'Transaction User'
    ..email = 'tx@example.com'
    ..connection = tx;
  
  await user.save();
  
  final order = Order()
    ..userId = user.id
    ..total = 149.99
    ..connection = tx;
  
  await order.save();
});
```

## 📊 Query Builder

### Basic Queries

```dart
// Select queries
final users = await query<User>()
  .where('active', true)
  .orderBy('name')
  .limit(10)
  .get();

// Complex conditions
final result = await query<User>()
  .where('age', '>=', 18)
  .where('city', 'in', ['New York', 'London', 'Tokyo'])
  .orWhere('premium', true)
  .get();

// Joins
final usersWithOrders = await query<User>()
  .join('orders', 'users.id', 'orders.user_id')
  .select(['users.*', 'orders.total'])
  .get();
```

### Aggregations

```dart
// Count
final userCount = await query<User>().count();

// Aggregates
final stats = await query<Order>()
  .select(['COUNT(*) as order_count', 'SUM(total) as total_revenue'])
  .where('status', 'completed')
  .first();

// Group by
final monthlySales = await query<Order>()
  .select(['DATE_FORMAT(created_at, "%Y-%m") as month', 'SUM(total) as revenue'])
  .groupBy('month')
  .orderBy('month')
  .get();
```

## 🔗 Database Adapters

### SQLite Adapter

**Status:** ✅ Production Ready

```dart
final sqlite = await SqliteAdapter.create({
  'path': './database.db',  // File path
  // or 'path': ':memory:'  // In-memory database
});

// Features:
// - Full SQL support
// - ACID transactions
// - Foreign key constraints
// - WAL mode for better concurrency
// - Prepared statements
```

**Documentation:** [sqlite_adapter.md](sqlite_adapter.md)

## 🔒 Security Features

### SQL Injection Prevention

```dart
// ✅ Safe - uses parameterized queries
await db.query(
  'SELECT * FROM users WHERE email = ? AND status = ?',
  [userEmail, 'active']
);

// ❌ Dangerous - vulnerable to SQL injection
await db.query(
  "SELECT * FROM users WHERE email = '$userEmail'"
);
```

### Input Validation

```dart
class User extends Model {
  @override
  List<String> validate() {
    final errors = <String>[];
    
    // Validate email format
    if (email != null && !_isValidEmail(email!)) {
      errors.add('Invalid email format');
    }
    
    // Validate length
    if (name != null && name!.length > 255) {
      errors.add('Name too long');
    }
    
    return errors;
  }
}
```

## 🧪 Testing

### In-Memory Databases

```dart
// Use in-memory SQLite for tests
final testDb = await SqliteAdapter.create({'path': ':memory:'});

// Run migrations
await runMigrations(testDb);

// Your tests here
test('should create user', () async {
  final user = User()
    ..name = 'Test User'
    ..email = 'test@example.com'
    ..connection = testDb;
  
  expect(await user.save(), isTrue);
  expect(user.id, isNotNull);
});
```

### Test Utilities

```dart
class DatabaseTestHelper {
  static Future<DatabaseConnection> createTestDatabase() async {
    final db = await SqliteAdapter.create({'path': ':memory:'});
    await runMigrations(db);
    return db;
  }
  
  static Future<void> seedTestData(DatabaseConnection db) async {
    await db.query(
      'INSERT INTO users (name, email) VALUES (?, ?)',
      ['Test User', 'test@example.com']
    );
  }
  
  static Future<void> clearTestData(DatabaseConnection db) async {
    await db.query('DELETE FROM users');
  }
}
```

## 📈 Performance Optimization

### Query Optimization

```dart
// Use indexes
await db.query('CREATE INDEX idx_users_email ON users(email)');

// Limit results
final users = await query<User>()
  .where('active', true)
  .limit(100)
  .get();

// Bind query values
final result = await db.query('SELECT * FROM users WHERE city = ?', ['London']);
```

### Caching

```dart
class CachedUserRepository extends UserRepository {
  final Map<int, User> _cache = {};
  
  @override
  Future<User?> find(int id) async {
    if (_cache.containsKey(id)) {
      return _cache[id];
    }
    
    final user = await super.find(id);
    if (user != null) {
      _cache[id] = user;
    }
    
    return user;
  }
}
```

## 🚨 Error Handling

### Database Exceptions

```dart
try {
  await db.query('INVALID SQL');
} on QueryException catch (e) {
  print('Query failed: ${e.message}');
  print('Details: ${e.details}');
} on ConnectionException catch (e) {
  print('Connection error: ${e.message}');
} on TransactionException catch (e) {
  print('Transaction error: ${e.message}');
}
```

### Validation Errors

```dart
final user = User()..name = ''; // Invalid

try {
  await user.save();
} on ValidationException catch (e) {
  print('Validation failed: ${e.message}');
  // Handle validation errors
}
```

## 🔗 Related Documentation

- **[SQLite Adapter](sqlite_adapter.md)** - Production-ready SQLite implementation
- **[Configuration](configuration.md)** - Database configuration settings
- **[Migrations](#applying-and-rolling-back-migrations)** - Database schema management
- **[Query Builder](#basic-queries)** - Advanced query construction
- **[Testing](#in-memory-databases)** - Database testing strategies

---

The database system provides enterprise-grade data persistence for Harpy applications. Choose your adapter and start building! Next, explore [HTTP Components](http.md) for request/response handling.
