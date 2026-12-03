## Decisions

### Behavior and execution

Keep OpenSpec requirements and scenarios as the behavior source. Harpy Spec references them without copying their text. The manifest may contain a schema version, change reference, selected acceptance scenarios, check identifiers, and a named workspace policy. Keep the scenario identifiers stable inside the manifest. Validate their references to the requirements and scenarios at the selected base revision. Reject unresolved references, duplicate identifiers, missing required scenario coverage, and unsupported versions.

The trusted project configuration defines approved verification commands and policy profiles. Task manifests choose identifiers, without defining commands, environment variables, secret values, or permission grants. Validate referenced paths inside the project and honor the outer execution policy. A plan preview is read-only.

At run start, capture the selected base revision and the digests of the manifest, referenced requirements, checker configuration, and trusted fixture bundle. Agent-edited specs and checks can be proposed in a diff. They take effect for verification after review as a new baseline. Record references in verification evidence so a changed contract cannot silently inherit a result.

### Illustrative manifest

This example shows the intended boundaries. Field names and serialization format are finalized with the first parser and fixture.

```yaml
version: 1
change: scaffold-agent-ready-resource
policy: local-fixture
acceptance:
  - id: tenant-ticket-list
    requirement: Generate a verifiable read-only resource
    scenario: Inspect the generated ticket list
    checks: [ticket-http-scope, ticket-html-scope]
```

`local-fixture` and both check identifiers resolve from the reviewed project configuration. Provider selection occurs at launch, so the same manifest is reusable across provider and coordination profiles.

### What to borrow

- OpenSpec provides change deltas, current requirements, archive history, and project-specific artifact schemas. Keep those mechanisms. Use a local schema extension only if the pilot shows a need for automatic manifest scaffolding.
- Spec Kit provides a useful model for resolving ambiguity and checking consistency from specification to implementation tasks. Keep unclear cases explicit and validate traceability before running an agent.
- SWE-bench provides a precedent for evaluating a patch independently in a reproducible environment. Apply that principle to Harpy acceptance scenarios and regression checks.

## Sources

- [OpenSpec](https://openspec.dev/)
- [Spec Kit cross-artifact analysis](https://github.com/github/spec-kit/blob/main/templates/commands/analyze.md)
- [SWE-bench evaluation harness](https://github.com/SWE-bench/SWE-bench)
