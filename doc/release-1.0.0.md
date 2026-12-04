# Release Harpy 1.0.0

[Documentation](README.md) · [Changelog](../CHANGELOG.md) ·
[Release pull request](https://github.com/moses-team-ru/harpy/pull/1)

## What ships

- A terminal workspace with Markdown chat, project integrations, and staged
  development from brainstorming through implementation and review.
- A local board linked to specifications, isolated Git candidates, and
  verification tied to the reviewed commit.
- A Shelf-based Dart framework with HTTP routing, database adapters, SQLite
  migrations, scheduled tasks, and resource scaffolding.

[Workspace guide](workspace.md) · [Candidate workflow](candidates.md) ·
[Framework overview](harpy_framework.md)

## Before merging

- [x] Confirm Harpy is owned by the verified
  [moses-team.ru publisher](https://pub.dev/publishers/moses-team.ru/packages).
- [ ] Review the release PR and confirm both GitHub checks pass for its latest
  revision. The compatibility job runs on Dart 3.10.0. The main check uses
  stable Dart for analysis, tests, example builds, scaffolding, MCP, a
  Linux terminal smoke test, and the package dry run.
- [ ] Inspect the dry-run file list. Confirm it includes the Harpy logo, the
  declared screenshots, the README, and the bundled skill references.
- [ ] Confirm the release GitHub App, tag rules, and pub.dev OIDC settings
  using the [publishing setup](../CONTRIBUTING.md#publishing-a-release).
  Check that the app can create `v1.0.0` and that the package's pub.dev
  settings allow tag pushes from `moses-team-ru/harpy` with the pattern
  `v{{version}}`.
- [ ] Review the 1.0.0 changelog and test a candidate from a clean checkout.
  For user acceptance, use a disposable Git project and a fresh
  `HARPY_STATE_DIR`. Run planning, implementation, review, and candidate
  verification.

## Merge and verify publication

1. Merge the release PR into `main`. After both CI jobs pass, the release
   GitHub App creates `v1.0.0` at the checked merge revision.
2. Follow **Publish to pub.dev**. It checks the tag against the version and
   `main` history, compiles the examples, and calls the official Dart
   publishing workflow with OIDC.
3. Confirm [Harpy on pub.dev](https://pub.dev/packages/harpy) lists version
   1.0.0. Activate that version in a fresh pub cache and run `harpy version`.
   Check the README and screenshots on the published package page.

If the tag is present and publishing failed, inspect and rerun that tag's
workflow after correcting the cause. Prepare a new version if the tagged
package needs code changes. See the [GitHub Actions history](https://github.com/moses-team-ru/harpy/actions).
