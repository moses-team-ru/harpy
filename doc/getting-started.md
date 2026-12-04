# Get started with Harpy

[Documentation](README.md) · [Workspace](workspace.md) · [Examples](examples.md)

## Install the CLI

Harpy requires Dart 3.10 or later. Install the published CLI with:

```bash
dart pub global activate harpy
harpy version
```

If `harpy` is missing from your shell, add the
[pub cache executable directory](https://dart.dev/tools/pub/cmd/pub-global#running-a-script-from-your-path)
to `PATH`. You can also use `dart pub global run harpy:harpy`.

To try the version in this repository, run `dart pub get` followed by
`dart run bin/harpy.dart` at the repository root.

## Open a project

Run `harpy` from a project directory. Press Tab to switch views and Ctrl-P
to search commands. To start an agent candidate, select an installed profile
and use a Git checkout with a committed `HEAD`.

Follow the [terminal workspace guide](workspace.md) for navigation and
[review a candidate](candidates.md) before applying agent changes.

Use [Integrations](project-integrations.md) to choose skills and MCP servers
for the project. Run [`/workflow`](workspace.md#develop-in-stages) to list the
brainstorm, plan, implement, and review stages.

## Scaffold a backend

```bash
harpy create my_api
cd my_api
dart pub get
dart run bin/my_api.dart serve
```

The generated application uses `lib/main.dart` and a project CLI at
`bin/my_api.dart`. Run `dart run bin/my_api.dart help` for its commands.
Use `harpy verify` to run Dart analysis and tests in the checkout.

For an existing Dart package, run `dart pub add harpy`. Start with the
[framework overview](harpy_framework.md) or [runnable examples](examples.md).
