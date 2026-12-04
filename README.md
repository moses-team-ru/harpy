# Harpy · Dart terminal IDE and backend framework

<p align="center">
  <img src="assets/logotype.png" alt="Harpy logo with an illustrated harpy" width="200" height="200">
</p>

Review agent changes, inspect Git and databases, and run project checks in the
terminal. Build JSON APIs with the included Shelf-based Dart framework.

[![pub.dev package](https://img.shields.io/pub/v/harpy.svg)](https://pub.dev/packages/harpy)
[![MIT license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

![Harpy agent chat after the implementation stage, with a source-file link and a browser link](assets/screenshots/workspace.webp)

## Quick start

Install Harpy with Dart 3.10 or later, then open an existing Git checkout:

```bash
dart pub global activate harpy
cd path/to/project
harpy
```

To try the workspace from this repository, run `dart pub get` followed by
`dart run bin/harpy.dart`.

## Terminal workspace

- Chat with a coding agent, read formatted Markdown replies, and click source
  and web links. Use `/links` for keyboard access.
- Review an agent's changes as a Git candidate. Verify the exact reviewed
  commit in an isolated checkout before applying it.
- Link specifications to Kanban cards, preview files and diffs, and inspect
  databases with read-only queries.
- Ask Codex to create Board cards and link specs through the bundled Harpy MCP.

Open **Integrations** next to **Project** to choose bundled Harpy skills,
project skills, and MCP servers. Use `/workflow` to see the four development
stages. Brainstorm an approach, plan the spec and tasks, implement with an
iterative review, or review the current change. Stages continue in the same
candidate checkout.

[Workspace guide](doc/workspace.md) · [Development stages](doc/workspace.md#develop-in-stages) ·
[Integrations](doc/project-integrations.md) · [Screenshot gallery](doc/workspace-gallery.md)

## Build a Dart API

Use `dart pub add harpy` in an existing Dart package:

```dart
import 'package:harpy/harpy.dart';

Future<void> main() async {
  final app = Harpy();
  app.get('/health', (request, response) => response.json({'status': 'ok'}));
  await app.listen(host: '127.0.0.1', port: 8080);
}
```

The framework includes HTTP routing, middleware, database adapters,
SQLite migrations, and scheduled tasks. Use `harpy create my_api` to scaffold
an application and its project CLI.

## Documentation

| Start here | What it covers |
| --- | --- |
| [Installation and first project](doc/getting-started.md) | Open a workspace, scaffold an API, and run checks. |
| [Documentation index](doc/README.md) | Guides for the terminal workspace, HTTP, databases, and deployment. |
| [Runnable examples](doc/examples.md) | Try CRUD APIs, SQLite and ORM, scheduling, and protected routes. |
| [Dart API reference](https://pub.dev/documentation/harpy/latest/) | Browse the published library API. |

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) ·
[Report an issue](https://github.com/moses-team-ru/harpy/issues) · [MIT license](LICENSE)
