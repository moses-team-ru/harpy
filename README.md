# Harpy

<p align="center">
  <img src="assets/logotype.png" alt="Harpy Logo" width="200" height="200">
</p>

Harpy is a terminal IDE and backend framework for Dart. Send tasks to coding
agents, review Git changes, and inspect database schemas in the terminal.
Build HTTP APIs with the included [Shelf](https://pub.dev/packages/shelf)
framework.

[![Pub Version](https://img.shields.io/pub/v/harpy.svg)](https://pub.dev/packages/harpy)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Dart](https://img.shields.io/badge/Dart-3.10+-blue.svg)](https://dart.dev)

Created by **Sergei Moiseev** ([sergey@moses-team.ru](mailto:sergey@moses-team.ru)).

## Terminal workspace

![Harpy terminal workspace with agent chat, project files, and Git changes](assets/screenshots/workspace.webp)

The screenshots show the development version of Harpy running in a terminal.
Relay Desk is a fictional project with a simulated agent response. To try
this version from the repository, run `dart pub get` and then
`dart run bin/harpy.dart`.

- **Work with agents.** Choose Codex, Claude Code, MiMo Code, or OpenCode.
  Agent turns run in a separate Git checkout, which you can open with
  `/candidate`. Local mode keeps drafts and runs local checks.
- **Navigate and inspect.** Switch projects, preview files, review Git
  diffs, and connect to databases for read-only inspection.
- **Track and verify work.** Link Kanban cards to Markdown specifications,
  run local checks with `/verify`, and expose project context and Harpy
  workflows to agent clients with `harpy mcp`.

[Quick start](#quick-start) · [Workspace tour](#workspace-tour) · [Workspace commands](#workspace-commands)

## Application framework

Build HTTP APIs with Shelf routing, middleware, authentication, SQLite
persistence, and scheduled tasks. Use the framework directly from Dart or
scaffold a new application from the command line.

### 🗄️ Database & ORM Features
- **SQLite** - File and in-memory databases, transactions, and migrations
- **Enhanced ORM System** 🆕 - Modern ORM with comprehensive features
  - **ModelRegistry** - Centralized model constructor registration and automatic instantiation
  - **copyWith() Method** - Flexible model copying with attribute changes
  - **Composite Primary Keys** - Advanced primary key handling for complex schemas
  - **Static ORM Methods** - Convenient static query methods (`where()`, `fetchOne()`, `fetchAll()`, etc.)
  - **Relationship System** - Complete relationship support (BelongsTo, HasMany, BelongsToMany, HasOne)
  - **Eager Loading** - Load relationships efficiently to prevent N+1 queries
- **Active Record Pattern** - Easy model-based database operations
- **Query Builder** - Type-safe, fluent query construction
- **Database Migrations** - Version control for your database schema
- **ACID Transactions** - Full transaction support with automatic rollback
- **Security First** - Built-in SQL injection prevention

### 🧪 Development & Testing
- **Testing Ready** - Easy to test with built-in testing utilities
- 🔧 **CLI Tools** - Project scaffolding and development tools

## Documentation

Complete documentation is available in the [`doc/`](doc/) folder:

- **[📖 Documentation Index](doc/README.md)** - Complete guide and component overview
- **[🚀 Framework Overview](doc/harpy_framework.md)** - Core concepts and getting started
- **[⚙️ Configuration](doc/configuration.md)** - Environment and file-based configuration
- **[🗄️ Database System](doc/database.md)** - ORM, adapters, and migrations
- **[📡 HTTP Components](doc/http.md)** - Request/response handling
- **[🔧 Middleware](doc/middleware.md)** - Authentication, CORS, logging, and custom middleware
- **[🛣️ Routing](doc/routing.md)** - URL routing and parameter extraction
- **[🖥️ Server](doc/server.md)** - Server implementation and deployment
- **[Runnable examples](doc/examples.md)** - HTTP APIs, SQLite, ORM, scheduling, and protected routes
- **[Release checklist](doc/release-1.0.0.md)** - Harpy 1.0.0 pilot and publication
- **[OpenSpec requirements](openspec/specs/)** - Framework behavior and scenarios

## Quick Start

Harpy requires Dart 3.10 or later. Running the framework test suite requires
Dart 3.11 or later.

### Installation

Add Harpy to your `pubspec.yaml`:

```yaml
dependencies:
  harpy: ^1.0.0
```

Install the terminal IDE globally:

```bash
dart pub global activate harpy
```

### Create a New Project

```bash
harpy create my_api
cd my_api
dart pub get
harpy
```

Use `harpy verify` to run local checks, or start the generated application
with `dart run bin/my_api.dart serve`.

The generated project includes:
- `lib/main.dart` - Main application code
- `bin/my_api.dart` - Project CLI with `serve`, `task`, `help`, and `version`

### Basic Usage

```dart
import 'package:harpy/harpy.dart';

void main() async {
  final app = Harpy();
  
  // Enable CORS and logging
  app.enableCors();
  app.enableLogging();
  
  // Basic route
  app.get('/', (req, res) {
    return res.json({
      'message': 'Welcome to Harpy!',
      'timestamp': DateTime.now().toIso8601String(),
    });
  });
  
  // Route with parameters
  app.get('/users/:id', (req, res) {
    final userId = req.params['id'];
    return res.json({'userId': userId});
  });
  
  // POST route with JSON body
  app.post('/users', (req, res) async {
    final body = await req.json();
    return res.status(201).json({
      'message': 'User created',
      'user': body,
    });
  });
  
  await app.listen(port: 3000);
  print('🚀 Server running on http://localhost:3000');
}
```

## Workspace tour

### Track tasks on the board

Open `/board` to see each project's backlog, work in progress, review, and
completed tasks. Select a card to see its linked specification and last run
outcome. Press `r` to send the card to the selected agent.

![Kanban board with eight cards across four stages and a selected card linked to a Markdown spec](assets/screenshots/board.webp)

### Preview files alongside Git changes

Use `/find pubspec.yaml` and press Enter to open a file. Harpy highlights
Dart, including `.g.dart` and `.freezed.dart`, YAML, lockfiles, and other
project formats, and renders Markdown for reading. From Git, use Ctrl-T
to switch between the preview and diff when both are available.

![Syntax-highlighted pubspec.yaml preview with a Git change list on the right](assets/screenshots/file-preview.webp)

### Inspect a database

Open `/db` and choose a discovered SQLite file to see tables, views, and
recorded Harpy migrations. Open an object from the right pane to preview
its rows and edit the read-only query. Connection helpers for PostgreSQL,
MySQL, MongoDB, and Redis can find published Docker ports.

![Read-only SQLite query with paged ticket rows and the expanded table schema](assets/screenshots/database.webp)

## 📖 Documentation

### Routing

Harpy supports all standard HTTP methods with parameter support:

```dart
// Basic routes
app.get('/users', handler);
app.post('/users', handler);
app.put('/users/:id', handler);
app.delete('/users/:id', handler);
app.patch('/users/:id', handler);

// Route parameters
app.get('/users/:id/posts/:postId', (req, res) {
  final userId = req.params['id'];
  final postId = req.params['postId'];
  return res.json({'userId': userId, 'postId': postId});
});

// Query parameters
app.get('/search', (req, res) {
  final query = req.query['q'];
  final limit = int.tryParse(req.query['limit'] ?? '10') ?? 10;
  return res.json({'query': query, 'limit': limit});
});

// Multiple methods
app.match(['GET', 'POST'], '/api/data', handler);
app.any('/api/wildcard', handler); // All methods
```

### Request & Response

#### Request Object

```dart
app.post('/api/data', (req, res) async {
  // HTTP method and path
  print(req.method); // POST
  print(req.path);   // /api/data
  
  // Headers
  final contentType = req.headers['content-type'];
  final userAgent = req.userAgent;
  
  // Route parameters
  final id = req.params['id'];
  
  // Query parameters
  final filter = req.query['filter'];
  
  // JSON body
  final body = await req.json();
  
  // Raw body
  final rawBody = await req.text();
  
  // Check content type
  if (req.isJson) {
    // Handle JSON request
  }
  
  return res.json({'received': body});
});
```

#### Response Object

```dart
app.get('/api/examples', (req, res) {
  // JSON response
  return res.json({'data': 'value'});
  
  // Text response
  return res.text('Hello, World!');
  
  // HTML response
  return res.html('<h1>Hello</h1>');
  
  // Status codes
  return res.status(201).json({'created': true});
  
  // Headers
  return res.header('X-Custom', 'value').json({});
  
  // Redirects
  return res.redirect('/new-location');
  
  // File responses
  return res.file(File('path/to/file.pdf'));
  
  // Common status helpers
  return res.ok({'success': true});           // 200
  return res.created({'id': 123});            // 201
  return res.badRequest({'error': 'Invalid'}); // 400
  return res.unauthorized({'error': 'Auth'});  // 401
  return res.notFound({'error': 'Not found'}); // 404
  return res.internalServerError({'error': 'Server error'}); // 500
});
```

### Middleware

#### Built-in Middleware

```dart
final app = Harpy();

// CORS
app.enableCors(
  origin: 'https://myapp.com',
  allowedMethods: ['GET', 'POST', 'PUT', 'DELETE'],
  allowedHeaders: ['Content-Type', 'Authorization'],
  credentials: true,
);

// Logging
app.enableLogging(
  logBody: true,     // Log request/response bodies
  logHeaders: false, // Log headers
);

// Authentication
app.enableAuth(
  jwtSecret: 'your-secret-key',
  excludePaths: ['/login', '/register', '/health'],
);
```

#### Custom Middleware

```dart
import 'package:shelf/shelf.dart' as shelf;

// Custom middleware
shelf.Middleware customMiddleware() {
  return (shelf.Handler innerHandler) {
    return (shelf.Request request) async {
      print('Before request: ${request.method} ${request.url}');
      
      final response = await innerHandler(request);
      
      print('After request: ${response.statusCode}');
      return response;
    };
  };
}

// Use custom middleware
app.use(customMiddleware());
```

### Database & ORM

Harpy provides SQLite connectivity, an ORM, and a migration system. See the [database guide](doc/database.md#supported-databases) for adapter status.

#### SQLite

```dart
import 'package:harpy/harpy.dart';

void main() async {
  // Direct SQLite connection
  final db = await SqliteAdapter.create({
    'path': './database.db', // or ':memory:' for in-memory DB
  });

  // Create tables
  await db.execute('''
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      email TEXT UNIQUE NOT NULL,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    )
  ''');

  // Insert with parameters (prevents SQL injection)
  await db.execute(
    'INSERT INTO users (name, email) VALUES (?, ?)',
    ['John Doe', 'john@example.com']
  );

  // Query data
  final result = await db.execute('SELECT * FROM users WHERE name LIKE ?', ['%John%']);
  for (final user in result.rows) {
    print('User: ${user['name']} (${user['email']})');
  }

  // Transactions
  final transaction = await db.beginTransaction();
  try {
    await transaction.execute('INSERT INTO users (name, email) VALUES (?, ?)', 
                             ['Alice', 'alice@example.com']);
    await transaction.execute('INSERT INTO users (name, email) VALUES (?, ?)', 
                             ['Bob', 'bob@example.com']);
    await transaction.commit();
  } on Exception catch (e) {
    await transaction.rollback();
    rethrow;
  }

  await db.disconnect();
}
```

#### Using Database Manager

```dart
// Connect to SQLite through the database manager
final database = await Database.connect({
  'type': 'sqlite',
  'path': './app_database.db',
});

// Use with automatic transaction handling
await database.transaction((tx) async {
  await tx.execute('INSERT INTO orders (user_id, total) VALUES (?, ?)', [1, 99.99]);
  await tx.execute('UPDATE inventory SET stock = stock - 1 WHERE id = ?', [1]);
  // Automatically commits on success, rolls back on error
});

// Get database info
final info = await database.getInfo();
print('Database: ${info['type']} v${info['version']}');
```

#### Enhanced ORM System 🆕

Harpy v0.1.3 introduces a completely redesigned ORM system with modern features:

```dart
import 'package:harpy/harpy.dart';

// 1. Register models with ModelRegistry
void registerModels() {
  ModelRegistry.register<User>(() => User());
  ModelRegistry.register<Post>(() => Post());
  ModelRegistry.register<Category>(() => Category());
}

// 2. Define enhanced models with new features
class User extends Model with ActiveRecord {
  @override
  String get tableName => 'users';
  
  // Primary key handling (single or composite)
  @override
  List<String> get primaryKey => ['id'];

  // Standard getters/setters
  String? get name => get<String>('name');
  set name(String? value) => setAttribute('name', value);

  String? get email => get<String>('email');
  set email(String? value) => setAttribute('email', value);

  bool get isActive => get<bool>('active') ?? false;
  set isActive(bool value) => setAttribute('active', value);

  // 🆕 Enhanced copyWith method
  User copyWith({String? name, String? email, bool? isActive}) {
    return super.copyWith<User>(attributes: {
      if (name != null) 'name': name,
      if (email != null) 'email': email,
      if (isActive != null) 'active': isActive,
    });
  }

  // 🆕 Relationships
  Future<List<Post>> get posts => hasMany<Post>('user_id');
  Future<Profile?> get profile => hasOne<Profile>('user_id');
  
  // 🆕 Many-to-many relationships
  Future<List<Category>> get categories => belongsToMany<Category>(
    'user_categories', 'user_id', 'category_id');
}

class Post extends Model with ActiveRecord {
  @override
  String get tableName => 'posts';

  String? get title => get<String>('title');
  set title(String? value) => setAttribute('title', value);

  String? get content => get<String>('content');
  set content(String? value) => setAttribute('content', value);

  int? get userId => get<int>('user_id');
  set userId(int? value) => setAttribute('user_id', value);

  // Relationships
  Future<User?> get author => belongsTo<User>('user_id');
}

// 3. 🆕 Static ORM Methods - Modern query interface
void demonstrateStaticMethods() async {
  // Initialize ModelRegistry
  registerModels();

  // Fetch all users
  final users = await User.fetchAll<User>();
  
  // Fetch with conditions
  final activeUsers = await User.where<User>('active', true);
  
  // Single record
  final user = await User.fetchOne<User>(
    where: 'email = ?', 
    parameters: ['john@example.com']
  );
  
  // Pagination
  final recentUsers = await User.fetchAll<User>(
    orderBy: 'created_at DESC',
    limit: 10,
    offset: 0,
  );
  
  // Count records
  final userCount = await User.count<User>();
  final activeUserCount = await User.count<User>(where: 'active = ?', parameters: [true]);
  
  // Check existence
  final emailExists = await User.exists<User>(
    where: 'email = ?', 
    parameters: ['test@example.com']
  );
  
  // Find by attributes (new convenience method)
  final usersByName = await User.findBy<User>({'name': 'John', 'active': true});
  
  // Bulk operations
  await User.updateWhere<User>(
    where: 'last_login < ?',
    parameters: [DateTime.now().subtract(Duration(days: 30))],
    attributes: {'active': false},
  );
  
  await User.deleteWhere<User>(
    where: 'active = ? AND created_at < ?',
    parameters: [false, DateTime.now().subtract(Duration(days: 90))],
  );
}

// 4. 🆕 Advanced relationship usage
void demonstrateRelationships() async {
  final user = await User.fetchOne<User>(where: 'id = ?', parameters: [1]);
  
  // Load relationships
  final userPosts = await user?.posts;
  final userProfile = await user?.profile;
  final userCategories = await user?.categories;
  
  // Many-to-many operations
  if (user != null) {
    final relationship = user.belongsToManyRelation<Category>(
      'user_categories', 'user_id', 'category_id');
    
    // Attach categories
    await relationship.attach([1, 2, 3], pivotData: {'assigned_at': DateTime.now()});
    
    // Detach categories  
    await relationship.detach([2]);
    
    // Sync categories (replaces all)
    await relationship.sync([1, 3, 4]);
  }
}

// 5. 🆕 Enhanced model copying and comparison
void demonstrateCopyWith() async {
  final user = await User.fetchOne<User>(where: 'id = ?', parameters: [1]);
  
  if (user != null) {
    // Create modified copy
    final updatedUser = user.copyWith(
      name: 'New Name',
      isActive: false,
    );
    
    // Original user unchanged
    print('Original: ${user.name}');   // 'John Doe'
    print('Updated: ${updatedUser.name}'); // 'New Name'
    
    // Save the updated copy
    await updatedUser.save();
    
    // Equality comparison (uses primary key)
    print('Same user: ${user == updatedUser}'); // true (same ID)
  }
}

// 6. 🆕 Composite primary keys support
class UserRole extends Model with ActiveRecord {
  @override
  String get tableName => 'user_roles';
  
  @override
  List<String> get primaryKey => ['user_id', 'role_id']; // Composite primary key
  
  int? get userId => get<int>('user_id');
  set userId(int? value) => setAttribute('user_id', value);
  
  int? get roleId => get<int>('role_id');
  set roleId(int? value) => setAttribute('role_id', value);
}
```

#### Models & Migrations

```dart
// Database migrations
class CreateUsersTable extends Migration {
  @override
  Future<void> up() async {
    await createTable('users', (table) {
      table.id();
      table.string('name', nullable: false);
      table.string('email', nullable: false);
      table.boolean('active', defaultValue: true);
      table.timestamps();
      table.unique(['email']);
      table.index(['name']);
      table.index(['active']);
    });
  }

  @override
  Future<void> down() async {
    await dropTable('users');
  }
}

class CreatePostsTable extends Migration {
  @override
  Future<void> up() async {
    await createTable('posts', (table) {
      table.id();
      table.string('title', nullable: false);
      table.text('content');
      table.integer('user_id', nullable: false);
      table.timestamps();
      table.foreignKey('user_id', references: 'users', column: 'id');
      table.index(['user_id']);
    });
  }

  @override
  Future<void> down() async {
    await dropTable('posts');
  }
}

// Many-to-many pivot table
class CreateUserCategoriesTable extends Migration {
  @override
  Future<void> up() async {
    await createTable('user_categories', (table) {
      table.integer('user_id', nullable: false);
      table.integer('category_id', nullable: false);
      table.timestamp('assigned_at', defaultValue: 'CURRENT_TIMESTAMP');
      table.primaryKey(['user_id', 'category_id']); // Composite primary key
      table.foreignKey('user_id', references: 'users', column: 'id');
      table.foreignKey('category_id', references: 'categories', column: 'id');
    });
  }

  @override
  Future<void> down() async {
    await dropTable('user_categories');
  }
}
```

#### Database Features

- ✅ **ACID Transactions**: Full transaction support with automatic rollback
- ✅ **Query Builder**: Type-safe, fluent query construction
- ✅ **Active Record Pattern**: Easy model-based database operations  
- ✅ **Repository Pattern**: Clean separation of data access logic
- ✅ **Database Migrations**: Version control for your database schema
- ✅ **Security**: Built-in SQL injection prevention

### Task Scheduling

Schedule background tasks with flexible timing:

```dart
import 'package:harpy/harpy.dart';

class CleanupTask extends Task {
  CleanupTask() : super.periodic(
    id: 'cleanup',
    interval: Duration(hours: 1),
  );
  
  @override
  Future<void> execute() async {
    // Cleanup logic
    print('Running cleanup...');
  }
  
  @override
  void finalize() {
    print('Cleanup task finalized');
  }
}

void main() async {
  final app = Harpy();
  app.enableScheduler();
  
  // Add periodic task
  app.addTask(CleanupTask());
  
  // Add scheduled task (runs at specific time)
  app.addTask(Task.scheduled(
    id: 'daily-report',
    scheduled: DateTime.utc(2025, 10, 8, 9, 0), // 09:00 UTC
  ));
  
  // Add instant task (runs once immediately)
  app.addTask(Task.instant(
    id: 'startup-init',
  ));
  
  await app.listen(port: 3000);
}
```

**Task Types:**
- **Periodic Tasks** - Run at regular intervals (e.g., every hour)
- **Scheduled Tasks** - Run at specific times (e.g., daily at 9 AM)
- **Instant Tasks** - Run once immediately on startup

**CLI Integration:**
Generate tasks using your project CLI:
```bash
dart run bin/myproject.dart task add cleanup
dart run bin/myproject.dart task list
```

See the [Scheduler Documentation](doc/scheduler.md) for more details.

### Configuration

Harpy supports flexible configuration management:

```dart
// From environment variables
final app = Harpy(); // Uses Configuration.fromEnvironment()

// From JSON file
final config = Configuration.fromJsonFile('config.json');
final app = Harpy(config: config);

// From map
final config = Configuration.fromMap({
  'port': 8080,
  'database': {'url': 'postgresql://localhost/mydb'},
});
final app = Harpy(config: config);

// Access configuration
final port = app.config.get<int>('port', 3000);
final dbUrl = app.config.get<String>('database.url');
final debug = app.config.get<bool>('debug', false);

// Required values (throws if missing)
final secret = app.config.getRequired<String>('jwt.secret');
```

### Sub-routers

Organize your routes with sub-routers:

```dart
// Create API router
final apiRouter = Router();
apiRouter.get('/users', getUsersHandler);
apiRouter.post('/users', createUserHandler);
apiRouter.get('/posts', getPostsHandler);

// Create admin router
final adminRouter = Router();
adminRouter.get('/stats', getStatsHandler);
adminRouter.delete('/users/:id', deleteUserHandler);

// Mount routers
app.mount('/api/v1', apiRouter);
app.mount('/admin', adminRouter);

// Routes will be available at:
// GET /api/v1/users
// POST /api/v1/users  
// GET /api/v1/posts
// GET /admin/stats
// DELETE /admin/users/:id
```

### Error Handling

```dart
app.get('/error-example', (req, res) {
  throw Exception('Something went wrong!');
  // Automatically returns 500 with error details
});

// Custom error handling in middleware
shelf.Middleware errorHandler() {
  return (shelf.Handler innerHandler) {
    return (shelf.Request request) async {
      try {
        return await innerHandler(request);
      } catch (error, stackTrace) {
        print('Error: $error');
        return shelf.Response.internalServerError(
          body: jsonEncode({'error': error.toString()}),
          headers: {'content-type': 'application/json'},
        );
      }
    };
  };
}

app.use(errorHandler());
```

### Testing

```dart
import 'package:test/test.dart';
import 'package:harpy/harpy.dart';

void main() {
  group('API Tests', () {
    late Harpy app;
    
    setUp(() {
      app = Harpy();
      app.get('/test', (req, res) => res.json({'test': true}));
    });
    
    test('should register routes', () {
      final routes = app.router.routes;
      expect(routes.length, equals(1));
      expect(routes.first.method, equals('GET'));
    });
  });
}
```

## Workspace commands

Launch `harpy` from a project directory. Use Tab to switch views, arrow keys
to navigate, and Enter to open the selected item. Click tabs and entries or
scroll through the active section with the mouse. See keyboard shortcuts under
the inspector, or press Ctrl-G to open them in the main pane. Ctrl-P or `/help`
opens the command palette. Type to filter by command or description, then
click an entry or press Enter. Commands that need arguments open in the
composer, where Tab offers completions. Ctrl-D exits. Harpy stores registered
projects, selected profiles, the chosen Git or Database pane, and database
references in the local state directory. Set `HARPY_STATE_DIR` to override its
location.

In the composer, Tab completes slash commands and supported arguments, including
skill names and paths for `/task-spec`, `/find`, `/project`, and `/connect sqlite`.
Press Tab again to cycle matching suggestions. Path completion is scoped to the
open workspace.

- **Workspace**, **Work**, and **Inspect** group the tabs. Brackets mark
  keyboard focus. The footer shows the active profile, turn progress and
  elapsed time, and local check results.
- **Project** shows workspaces above a separated project file section.
  Use Ctrl-O for workspaces and Ctrl-F to search files. Previews highlight Dart
  (including generated `.g.dart` and `.freezed.dart` files), YAML and lock files,
  JSON and ARB, XML, properties, and TOML. Markdown previews format and wrap
  text. In Git, Ctrl-T switches between an available diff and its file preview.
- **Agents** remembers your choice per workspace. In Local mode, the composer
  holds a local draft. Codex, Claude Code, MiMo Code, and OpenCode send turns
  from a separate Git checkout of the workspace's current commit. The chat
  labels your messages, agent replies, and system diagnostics. The current
  agent operation appears below the visible messages. Use the
  composer buttons or Enter to submit. Use the arrow keys or Page Up and
  Page Down to read history.
  Use `/stop` to cancel, `/candidate` to open the checkout, and `/new` to start
  a new conversation. Codex supports editing in its workspace sandbox.
  Claude Code, MiMo Code, and OpenCode run with tool access disabled.
  Claude Code uses `ANTHROPIC_API_KEY`. MiMo Code and OpenCode use their
  stored login and an isolated configuration. To choose a model, set
  `HARPY_MIMO_MODEL` or `HARPY_OPENCODE_MODEL` to its `provider/model` identifier
  before launching Harpy. All profiles time out after five minutes with no
  reply or command activity. Set `HARPY_AGENT_IDLE_TIMEOUT_SECONDS` to use a
  different interval. Harpy still accepts the older OpenCode-specific setting
  if the shared setting is absent. Provider errors appear in the conversation,
  including authentication, access, usage limits, and connection failures.
- **Framework context** gives every profile Harpy workflow instructions and
  project metadata from the candidate checkout. Codex also gets the local
  `harpy_project`, `harpy_workflow`, and `harpy_skill` MCP tools. To use those tools from an
  external MCP client, run `harpy mcp` over stdio with the project's directory
  as the working directory. Run `harpy inspect --json` for the same project
  metadata and diagnostics from the shell. New projects include
  `harpy.project.json`. The report lists its declared routes and migrations
  as partial offline metadata, and includes the supported local checks.
- **Skills** cover setup, HTTP resources, data, verification, and security. Use
  `/skill` to list workflows, `/skill resource` to pin a workflow to the
  workspace, or `/skill auto` to let the profile choose. The CLI exposes
  the same instructions through `harpy skill <name>`. Add `--json` to see the
  installed digest and workspace copy status, or `--preview` to inspect the
  proposed content. The canonical references are in [Harpy Development](skills/harpy-development/SKILL.md).
- **Database** discovers SQLite files and offers read-only query previews for
  SQLite, PostgreSQL, MySQL, MongoDB, and Redis. Choose an engine to open the
  connection helper. Harpy remembers the file path or the environment
  variable name after a successful connection. [Database setup](doc/database.md#terminal-database-inspector)
- **Board** stores tasks by project. Enter a title and an optional description.
  Press `n` to add a card, Enter to edit it, or `s` to go to **Spec file**.
  Use Tab to complete a Markdown path in that field. Use the arrows to switch
  fields, Enter to save, and Esc to cancel. Select an agent and press `r` to run
  the card using its title and description. Commit the file beforehand if you
  link a specification. Harpy records the outcome on the card.
  Use `[` and `]` to move the card after reviewing the outcome.
- **Terminal colors** distinguish file types, Git statuses, board columns,
  and feedback. Set `NO_COLOR=1` to use text markers and labels alone.
- **Checks** shows Dart analysis and tests as a pipeline for the selected
  project. Use `/verify` to run the pipeline or `/checks` to open it.
  Select a completed step and press Enter to open its log. Use `/runs [id]`
  to inspect recorded harness outcomes and evidence or `harpy runs list` from
  the shell.

See [Framework runtime](doc/framework-runtime.md) for typed contracts, browser
forms, jobs, OAuth-protected MCP, and the verified run workflow.

### Review and apply a candidate

Start Harpy from the source checkout on the Git branch where you intend to
apply the change. After the agent turn, use `/candidate list` to find retained
work or `/candidate <id>` to open its checkout. `/candidate` opens the latest
candidate. Starting another conversation or restarting Harpy preserves
candidate worktrees.

1. Run `/candidate review <id>` and review the diff against the original
   branch tip. The review identifies the exact Git commit and includes
   non-ignored new files.
2. Run `/candidate verify <id>`. Harpy resolves dependencies offline and runs
   Dart analysis and tests in an isolated checkout of the reviewed commit.
   It requires bubblewrap on Linux or sandbox-exec on macOS. Populate the
   Dart package cache first. Linux checks have a private loopback interface
   and macOS checks have sockets disabled. Review and verify again after
   editing the candidate. Use `/candidate checks <id>` to reopen the results.
3. Run `/candidate apply <id>` and confirm with Enter or the command it
   displays. Harpy fast-forwards the original branch if the destination is
   clean and still at the recorded base. If the destination has local edits
   or has moved, the candidate remains available for review.
4. Use `/candidate discard <id>` and confirm to remove a draft worktree and
   its seal references. Harpy also removes superseded seals and seals for
   applied candidates. Unreferenced Git objects expire through normal Git
   housekeeping.

The shell provides offline project metadata and verification results,
including machine-readable output for scripts.

```bash
harpy inspect --json
harpy verify
harpy verify --json
```

Preview a committed Harpy Spec task with
`harpy spec plan <manifest> --json --ref <reviewed-commit>`. The plan records
the Git revision, the hashes of the task documents, the workspace policy,
and the registered checks mapped to each scenario. See the
[Harpy Spec contract](openspec/changes/archive/2026-12-04-define-harpy-spec/design.md) for the
manifest and registry formats.

## 🏗 Project Structure

```
my_harpy_project/
├── bin/
│   └── main.dart          # Application entry point
├── lib/
│   ├── handlers/          # Route handlers
│   ├── middleware/        # Custom middleware
│   ├── models/           # Data models
│   └── services/         # Business logic
├── test/                 # Tests
├── config.json           # Configuration file
├── pubspec.yaml
└── README.md
```

## 🔧 Advanced Usage

### Custom Server Configuration

```dart
import 'dart:io';

final app = Harpy();

// Custom host and port
await app.listen(host: '0.0.0.0', port: 8080);

// HTTPS support
final context = SecurityContext()
  ..useCertificateChain('server.crt')
  ..usePrivateKey('server.key');

await app.listen(
  host: 'localhost',
  port: 443,
  securityContext: context,
);
```

### Environment-based Configuration

Create a `config.json` file:

```json
{
  "port": 3000,
  "database": {
    "host": "localhost",
    "port": 5432,
    "name": "myapp"
  },
  "jwt": {
    "secret": "your-secret-key",
    "expiresIn": "24h"
  }
}
```

Use environment variables (takes precedence over config files):

```bash
export PORT=8080
export DATABASE_HOST=prod-db.example.com
export JWT_SECRET=super-secret-key
```

## 📋 TODO

### High Priority
- [ ] **Extend Redis support**
  - Add explicit transactions, Pub/Sub, and streaming support
  - Add connection pooling and cluster support
  - Comprehensive testing suite

### Medium Priority
- [ ] **Enhanced Query Builder**
  - Add support for complex JOIN operations across all adapters
  - Implement subquery support
  - Add query optimization hints

- [ ] **Advanced ORM Features**
  - Model validation and serialization
  - Schema synchronization

### Low Priority
- [ ] **Additional Database Adapters**
  - CouchDB support
  - InfluxDB for time-series data
  - Neo4j for graph databases

- [ ] **Performance Optimizations**
  - Query result caching
  - Connection pool optimization
  - Benchmark suite and performance monitoring

## 🤝 Contributing

We welcome contributions! Please see our [Contributing Guide](CONTRIBUTING.md) for details.

### Development Setup

```bash
git clone https://github.com/moses-team-ru/harpy.git
cd harpy
dart pub get
dart test
```

## 📄 License

Harpy is released under the [MIT License](LICENSE).

## 🙏 Acknowledgments

- Built on top of the excellent [Shelf](https://pub.dev/packages/shelf) package
- Inspired by Express.js and other modern web frameworks
- Thanks to the Dart community for their support
