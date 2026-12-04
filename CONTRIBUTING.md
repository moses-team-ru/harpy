# Contributing to Harpy

Use the [GitHub issue tracker](https://github.com/moses-team-ru/harpy/issues)
to report bugs and request features. For bug reports, include the Dart and
Harpy versions, steps to reproduce, and the expected and actual results.

## Development Setup

Fork the repository and create a branch from `main`.

```bash
git clone https://github.com/moses-team-ru/harpy.git
cd harpy
dart pub get
dart run bin/harpy.dart verify
```

Run the SQLite example from the repository root.

See [Runnable examples](doc/examples.md) for setup and run commands.

## OpenSpec Workflow

Install the [OpenSpec CLI](https://openspec.dev/) to work on
behavior changes. The [main specs](openspec/specs/) describe current behavior.
Each proposed change lives in `openspec/changes/<change-id>/` and includes a
proposal, design, tasks, and requirement changes. Write documentation and specs
in English.

1. Run `openspec new change <change-id>` and describe the intended behavior and
   scenarios before implementing it.
2. Implement the change and update the affected guides and tests. Format Dart
   files with `dart format`, then run `dart analyze` and `dart test`.
3. Run `openspec validate --all --strict`. When the implementation and tasks
   are complete, run `openspec archive <change-id>` to merge the requirement
   changes into the main specs and move the change to the archive.
4. Open a pull request with the code, specs, documentation, and test results.

CI also checks the generated application's health route and exercises the
terminal workspace in a pseudo-terminal. On macOS or Linux, run
`python3 .github/scripts/check_scaffold.py` and
`python3 .github/scripts/check_terminal_workspace.py` after `dart pub get`.

Follow [Effective Dart](https://dart.dev/effective-dart/style) and document
public APIs. Keep issue and pull request discussions respectful.

## Publishing a Release

In the release pull request, bump the version in `pubspec.yaml` and
`bin/harpy.dart`, and add the version to `CHANGELOG.md`. Pull requests and
`release/**` branches run the compatibility checks, stable Dart CI, and
`dart pub publish --dry-run`. A successful push to `main` can also create
`v<version>` at the checked commit if the version is unpublished. The tag
triggers **Publish to pub.dev**, which verifies the version and `main`
history, compiles the examples, and publishes through pub.dev OIDC.

Repository setup for automatic releases:

1. Install a GitHub App on `moses-team-ru/harpy` with **Contents: Read and
   write**. If a ruleset restricts creation of `v*` tags, allow the release
   app to create them.
2. In GitHub Actions settings, set the `HARPY_RELEASE_APP_CLIENT_ID` repository
   variable and the `HARPY_RELEASE_APP_PRIVATE_KEY` repository secret.
3. An admin of the [moses-team.ru publisher](https://pub.dev/publishers/moses-team.ru/packages)
   can manage the package's GitHub Actions settings in
   [pub.dev package admin](https://pub.dev/packages/harpy/admin). Enable
   publishing from tag pushes for `moses-team-ru/harpy` with the pattern
   `v{{version}}`. The workflow uses the package's repository and tag
   configuration. If pub.dev requires a GitHub environment, pass that
   environment to the publishing workflow and configure it in GitHub.

If publishing fails after a tag is pushed, inspect and rerun that tag's
**Publish to pub.dev** run. If the tagged code needs changes, prepare a new
version and let CI create a new tag.

## License

By contributing, you agree to license your contributions under the
[MIT License](LICENSE).
