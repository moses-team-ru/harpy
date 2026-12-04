# Harpy Spec

## Purpose

Define how Harpy validates task manifests and previews verification plans against a selected Git revision and trusted project configuration.

## Requirements

### Requirement: Resolve a versioned task manifest
Harpy Spec SHALL support a versioned manifest that links selected OpenSpec scenarios to stable scenario and registered check identifiers. Required scenarios SHALL have at least one registered check.

#### Scenario: Preview a valid task
- **WHEN** a user validates and previews a manifest with resolvable scenarios and checks
- **THEN** the CLI emits a structured plan without launching the agent or running checks

#### Scenario: A required scenario has no check
- **WHEN** a required scenario references a missing check or has no check assigned
- **THEN** validation fails before a run starts and identifies the scenario and missing reference

### Requirement: Resolve from trusted configuration
The harness SHALL resolve check identifiers and workspace policies from trusted project configuration. Run preparation SHALL record the revision and contract digests used to produce the plan.

#### Scenario: A task tries to supply its own verification command
- **WHEN** a manifest defines an executable command in place of a registered check identifier
- **THEN** validation rejects the manifest without executing the command
