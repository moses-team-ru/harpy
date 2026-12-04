## Context

Harpy starts applications through editable Dart entry points. Projects can register routes dynamically, so an offline inspector cannot promise a complete list of runtime routes.

## Decisions

Start with a project manifest or generated declarations that enumerate paths, resources, migrations, and verification commands. Prefer data already present in the project. Use explicit provenance for declared and unavailable values. Avoid executing application code or evaluating infrastructure configuration to fill gaps. Provide a versioned JSON payload with stable diagnostic codes and relative file paths. Use the disposable ticket fixture to test a healthy project, a stale declared path, and a broken entry point. Connect scaffold generation to the inspection format so the two cannot silently drift.

## Implemented contract

The baseline CLI and MCP fixture reported package identity, known workspace
paths, and the fixed Dart checks. Route and migration information was
unavailable, so agents had to inspect the application's Dart source.

Version 1 of `harpy.project.json` accepts `routes` entries with `method`,
`path`, and a workspace-relative Dart `source`. The `migrations` list accepts
workspace-relative Dart or SQL filenames. The CLI still supplies the fixed
verification commands. Reports mark declared categories as partial and
identify their source. Missing or invalid declarations leave the category
unavailable. Missing files, invalid entries, and invalid manifests produce
stable diagnostic codes. Inspection reads project metadata without opening
route sources or migration files.
