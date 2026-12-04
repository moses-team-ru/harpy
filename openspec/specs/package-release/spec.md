# Package release

## Purpose

Define the checks that gate automated Harpy publication to pub.dev.

## Requirements

### Requirement: Validate release changes before creating a tag

Release branches and pull requests SHALL run the package dry run. The
automatic release workflow SHALL create a tag only for an unpublished
version on a checked `main` push after compatibility and release checks pass.

#### Scenario: Check a release pull request

- **WHEN** GitHub checks a pull request that contains a release change
- **THEN** CI verifies the minimum supported Dart SDK and runs the publication dry run without pushing a tag

#### Scenario: Release an unpublished version on main

- **WHEN** both CI jobs succeed on a push to `main` and the package version is unpublished with no existing release tag
- **THEN** the release GitHub App pushes `v<version>` at the checked commit

### Requirement: Publish from a matching release tag

The publish workflow SHALL verify that the tag matches the package and
CLI versions and points to a commit in `main` history. It SHALL compile
the examples before requesting publication through pub.dev OIDC.

#### Scenario: Reject a mismatched or unmerged tag

- **WHEN** the tag differs from the package version or the tagged commit is outside `main` history
- **THEN** the workflow fails before publication
