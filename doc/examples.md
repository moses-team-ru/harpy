# Runnable Harpy examples

Run the examples from the repository root with the Dart SDK required by
[Harpy](../README.md#quick-start).

```sh
cd example
dart pub get
dart run main.dart
```

Stay in `example/` and substitute any of the filenames below. The HTTP servers
listen on loopback. Run requests from a second terminal and use Ctrl+C to
stop a server. Each in-memory example creates fresh state on every run.

| Example | What it demonstrates | What to try |
| --- | --- | --- |
| [`main.dart`](../example/main.dart) | SQLite-backed users API with a startup migration, Active Record, and CRUD routes | `GET http://127.0.0.1:3000/health` or `GET /users` |
| [`simple_blog_api.dart`](../example/simple_blog_api.dart) | JSON request handling and CRUD routes for in-memory posts | `GET http://127.0.0.1:3001/posts` |
| [`ecommerce_api.dart`](../example/ecommerce_api.dart) | Read-only catalog, route parameters, and a 404 for missing products | `GET http://127.0.0.1:3002/api/products/1` |
| [`scheduler_example.dart`](../example/scheduler_example.dart) | Immediate, periodic, and one-time scheduled tasks | `GET http://127.0.0.1:3003/tasks` and watch the server's task log |
| [`sqlite_example.dart`](../example/sqlite_example.dart) | Direct queries against an in-memory SQLite database | Run it and inspect the database information and query output |
| [`enhanced_orm_example.dart`](../example/enhanced_orm_example.dart) | Model registration, static queries, copying records, and eager loading of relationships | Run it and follow the relationship queries in the output |
| [`protected_ticket_routes.dart`](../example/protected_ticket_routes.dart) | One tenant-scoped update operation shared by browser and JSON routes, with CSRF protection and optimistic writes | Run the in-process demo and see an unauthenticated edit return HTTP 401 |

After starting the users API, create and list a user:

```sh
curl -fsS http://127.0.0.1:3000/users \
  -H 'Content-Type: application/json' \
  --data '{"name":"Ada","email":"ada@example.invalid"}'
curl -fsS http://127.0.0.1:3000/users
```

See the [database guide](database.md) for persistence and
[framework runtime](framework-runtime.md#application-operations) for
configuring verified identity and protected forms.
