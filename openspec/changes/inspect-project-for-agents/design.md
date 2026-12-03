## Context

Harpy starts applications through editable Dart entry points. Projects can register routes dynamically, so an offline inspector cannot promise a complete list of runtime routes.

## Decisions

Start with a project manifest or generated declarations that enumerate paths, resources, migrations, and verification commands. Prefer data already present in the project. Use explicit provenance for declared and unavailable values. Avoid executing application code or evaluating infrastructure configuration to fill gaps. Provide a versioned JSON payload with stable diagnostic codes and relative file paths. Use the disposable ticket fixture to test a healthy project, a stale declared path, and a broken entry point. Connect scaffold generation to the inspection format so the two cannot silently drift.
