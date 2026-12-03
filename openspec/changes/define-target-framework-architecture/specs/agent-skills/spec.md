## ADDED Requirements

### Requirement: Distribute and identify versioned skills

Harpy SHALL bundle immutable skills with the installed package, with a
manifest identifying skill ID, content revision, digest and compatible
framework versions. The CLI, terminal workspace and local MCP SHALL
resolve the same skill revision and metadata for a given profile and
workspace. Harpy SHALL report a copied skill as stale or incompatible
when its manifest differs from the selected supported revision.

#### Scenario: The project has an older copied skill

- **WHEN** a client resolves a skill whose project copy is stale
- **THEN** it can inspect the installed revision and preview the proposed update
- **AND** Harpy does not replace the copied file until the user applies the update

#### Scenario: The same skill is loaded from CLI and local MCP

- **WHEN** both clients request the skill under the same effective policy
- **THEN** both report the same content digest and compatibility information

### Requirement: Preserve trust boundaries for skills

Harpy SHALL identify explicitly reviewed project overrides and pin their
effective versions and digests in agent run evidence. A skill SHALL NOT
grant tool permissions, add trusted commands or modify the frozen
acceptance set. Harpy SHALL treat unreviewed skill text as untrusted
project content.

#### Scenario: A candidate changes a skill

- **WHEN** a candidate edits its local version of a skill during a run
- **THEN** the pinned skill revision and granted permissions remain unchanged
- **AND** the edit is available as a candidate change for review
