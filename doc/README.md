# Harpy Documentation

[Harpy](../README.md) combines a terminal development workspace with a Dart
application framework. The workspace lets you browse project files, review Git
changes, inspect databases, and run checks.

## Get started

- [Quick start](../README.md#quick-start) covers installation and opening the workspace.
- [Framework overview](harpy_framework.md) shows how to organize and test an application.
- [Runnable examples](examples.md) covers the seven programs in `example/`.
- [Resource scaffolding](resource_scaffolding.md) shows how to preview and generate a tenant-scoped resource.
- [Terminal workspace commands](../README.md#workspace-commands) covers checks, candidate review, and agent workflows.

## Build an application

- [Configuration](configuration.md) covers environment variables, JSON files, and programmatic configuration.
- [HTTP components](http.md) covers requests, responses, headers, and status codes.
- [Routing](routing.md) covers parameters, sub-routers, and route matching.
- [Middleware](middleware.md) covers CORS, [authentication](middleware.md#authentication-middleware), logging, and custom middleware.
- [Database system](database.md) covers [adapter support](database.md#supported-databases), [migrations](database.md#applying-and-rolling-back-migrations), and the [query builder](database.md#basic-queries).
- [SQLite adapter](sqlite_adapter.md) covers file and in-memory connections.
- [Scheduler](scheduler.md) covers scheduled, periodic, and immediate tasks.
- [Stripe webhooks](webhooks.md) covers signature verification and durable processing.
- [Framework runtime](framework-runtime.md) covers typed operations, protected forms, durable jobs, approved actions, MCP, and run evidence.

## Test, deploy, and release

- [Server guide](server.md) covers [HTTPS](server.md#basic-https-setup), [health checks](server.md#server-health-checks), [monitoring](server.md#request-metrics), and [container deployment](server.md#dockerfile).
- [HTTP tests](http.md#testing-request-handling) and [database tests](database.md#in-memory-databases) show how to exercise application behavior.
- [Security review and deployment checklist](../skills/harpy-development/references/security.md) covers credentials, isolation, and network controls.
- [Release checklist for 1.0.0](release-1.0.0.md) covers the pilot, verification, and publication.
- [Contributing](../CONTRIBUTING.md) covers development setup and the OpenSpec workflow.

See the [public Dart exports](../lib/harpy.dart) and [OpenSpec requirements](../openspec/specs/) for the framework's public entry point and supported behavior.
