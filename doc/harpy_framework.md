# Harpy Framework Overview

Harpy is a Dart application framework built on Shelf. A `Harpy` instance
owns the router, middleware pipeline, and services configured for an
application. A request passes through middleware into a matched route. The
route reads a `Request` and returns a `Response`.

## Getting started

Follow the [quick start](getting-started.md) to install Harpy and run
your first API, or run one of the [repository examples](examples.md).
For a scaffold, run `harpy create <project_name>`. The generated application
starts from `lib/main.dart`. Its `bin/<project_name>.dart` file provides the
project CLI.

## Application structure

For a small service, keep route registration and startup together. As the
service grows, move route registration into area-specific modules and pass
dependencies such as a database connection or service to each module. Keep
process startup, shutdown, and configuration in the entry point. For example:

```text
lib/
  main.dart                # Build the app and start the server
  src/
    users/
      routes.dart          # Register the user routes
      service.dart         # Implement user operations
    migrations/            # Keep reviewed database migrations
bin/
  my_app.dart              # Generated project commands
test/
  users_test.dart          # Exercise the routes
```

Group related endpoints under a prefix with [sub-routers](routing.md#basic-sub-routing).
Configure shared middleware at the application level, and apply narrower
policies as [route-specific middleware](middleware.md#route-specific-middleware).

## Testing

Exercise a route in process when the test focuses on request handling. Register
the route on a fresh instance and send a Shelf request through the router.
This works without opening a listening port.

```dart
import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

void main() {
  test('health route returns 200', () async {
    final app = Harpy()
      ..get('/health', (_, res) => res.json({'status': 'healthy'}));
    addTearDown(app.close);

    final response = await app.router.toHandler()(
      shelf.Request('GET', Uri.parse('http://localhost/health')),
    );

    expect(response.statusCode, 200);
    expect(await response.readAsString(), contains('healthy'));
  });
}
```

Use [in-memory SQLite](database.md#in-memory-databases) for tests with isolated
database state. Use the [server tests](server.md#server-testing) when scope
includes the listening socket or lifecycle.

## Component guides

- [HTTP](http.md) and [routing](routing.md) cover requests, responses, and endpoint registration.
- [Configuration](configuration.md) and [middleware](middleware.md) cover environment settings and the request pipeline.
- [Database](database.md), [SQLite](sqlite_adapter.md), and [resource scaffolding](resource_scaffolding.md) cover persistence and generated APIs.
- [Server lifecycle](server.md) covers logging, health checks, and monitoring. See [deployment](deployment.md) for packaging.
- [Framework runtime](framework-runtime.md) covers typed operations, authentication, forms, queues, and runtime MCP.
