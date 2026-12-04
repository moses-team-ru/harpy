# Verify Generated Harpy Projects

## Why

The CLI reports an older framework version than the package and writes a different dependency constraint into generated projects. The repository has a tag-triggered publish workflow and no pull-request check that exercises the generated app.

## What Changes

- Keep framework version output and the scaffolded dependency constraint aligned with a single release version.
- Propagate the application's exit status from the generated `serve` command.
- Add a pull-request check that generates a fresh project and exercises its documented quick start.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines version consistency and generated server startup behavior.

## Impact

Affects the package CLI, generated project manifest and local CLI, and GitHub Actions. The existing package publish workflow can continue to publish on tags.
