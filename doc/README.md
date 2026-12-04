# Harpy documentation

[Project README](../README.md) · [Changelog](../CHANGELOG.md)

## Start here

- [Install Harpy and create a project](getting-started.md)
- [Run an example application](examples.md)
- [Explore the workspace in screenshots](workspace-gallery.md)

## Work in the terminal

- [Navigate the workspace, chat with agents, and open links](workspace.md)
- [Brainstorm, plan specs and tasks, implement, and review](workspace.md#develop-in-stages)
- [Manage per-project skills and MCP servers](project-integrations.md)
- [Review, verify, apply, or discard a Git candidate](candidates.md)
- [Inspect databases and capture PostgreSQL schema snapshots](database-inspector.md)

## Build an application

| Guide | What it covers |
| --- | --- |
| [Framework overview](harpy_framework.md) | Project structure and in-process HTTP testing. |
| [Routing](routing.md) and [HTTP handling](http.md) | Routes, parameters, middleware chains, requests, and responses. |
| [Middleware](middleware.md) and [configuration](configuration.md) | Authentication, CORS, logging, and environment-based configuration. |
| [Database connections](database.md) and [SQLite](sqlite_adapter.md) | Supported adapters, transactions, and in-memory database tests. |
| [ORM, query builder, and migrations](orm.md) | Models, relationships, repositories, and schema changes. |
| [Resource scaffolding](resource_scaffolding.md) and [scheduled tasks](scheduler.md) | Generate a tenant-scoped resource or manage background tasks. |
| [Runtime contracts](framework-runtime.md) and [Stripe webhooks](webhooks.md) | Protected forms, durable jobs, approved actions, MCP, and webhook handling. |

## Operate and maintain

- [Configure, monitor, and test the server](server.md)
- [Deploy with Docker or a cloud platform](deployment.md)
- [Review security and deployment controls](../skills/harpy-development/references/security.md)
- [Browse the published Dart API](https://pub.dev/documentation/harpy/latest/)
- [Contribute](../CONTRIBUTING.md) or follow the [release checklist](release-1.0.0.md)
