## Decisions

### Behavior and execution

Keep OpenSpec requirements and scenarios as the behavior source. Harpy Spec references them without copying their text. The manifest may contain a schema version, change reference, selected acceptance scenarios, check identifiers, and a named workspace policy. Keep the scenario identifiers stable inside the manifest. Validate their references to the requirements and scenarios at the selected base revision. Reject unresolved references, duplicate identifiers, missing required scenario coverage, and unsupported versions.

The trusted project configuration defines approved verification commands and policy profiles. Task manifests choose identifiers, without defining commands, environment variables, secret values, or permission grants. Validate referenced paths inside the project and honor the outer execution policy. A plan preview is read-only.

At run start, capture the selected base revision and the digests of the manifest, referenced requirements, checker configuration, and trusted fixture bundle. Agent-edited specs and checks can be proposed in a diff. They take effect for verification after review as a new baseline. Record references in verification evidence so a changed contract cannot silently inherit a result.

### Version 1 plan inputs

The task manifest is a JSON file in the project. This example references the
ticket pilot and assumes that the project has registered its acceptance check.

```json
{
  "version": 1,
  "change": "scaffold-agent-ready-resource",
  "policy": "local-fixture",
  "acceptance": [
    {
      "id": "tenant-ticket-list",
      "capability": "project-cli",
      "requirement": "Generate a verifiable read-only resource",
      "scenario": "Inspect the generated ticket list",
      "checks": ["ticket-read"]
    }
  ]
}
```

A reviewed `harpy.checks.json` in the project root defines the policy
and check registrations. A registration identifies the scenarios it is
approved to verify. The optional required map identifies acceptance
scenarios that the task for a change must include.

```json
{
  "version": 1,
  "policies": {
    "local-fixture": {"workspaceWrite": true, "network": false}
  },
  "checks": {
    "ticket-read": {
      "argv": ["dart", "test", "test/acceptance/ticket_read_test.dart"],
      "covers": [
        {
          "change": "scaffold-agent-ready-resource",
          "capability": "project-cli",
          "requirement": "Generate a verifiable read-only resource",
          "scenario": "Inspect the generated ticket list"
        }
      ]
    }
  },
  "required": {
    "scaffold-agent-ready-resource": [
      {
        "capability": "project-cli",
        "requirement": "Generate a verifiable read-only resource",
        "scenario": "Inspect the generated ticket list"
      }
    ]
  }
}
```

Run `harpy spec plan ticket.harpy.json --json --ref <reviewed-commit>` with paths
relative to the repository root. The default revision is `HEAD`. The planner
uses the selected commit's inputs and reports a SHA-256 digest for each
document. Validation errors use `error.code` and `error.subject` with a nonzero
exit status. Keep secrets out of the registry since the plan includes the
selected argument vectors. The permissions describe the requested
workspace for the future executor. The preview performs Git reads only.

### What to borrow

- OpenSpec provides change deltas, current requirements, archive history, and project-specific artifact schemas. Keep those mechanisms. Use a local schema extension only if the pilot shows a need for automatic manifest scaffolding.
- Spec Kit provides a useful model for resolving ambiguity and checking consistency from specification to implementation tasks. Keep unclear cases explicit and validate traceability before running an agent.
- SWE-bench provides a precedent for evaluating a patch independently in a reproducible environment. Apply that principle to Harpy acceptance scenarios and regression checks.

## Sources

- [OpenSpec](https://openspec.dev/)
- [Spec Kit cross-artifact analysis](https://github.com/github/spec-kit/blob/main/templates/commands/analyze.md)
- [SWE-bench evaluation harness](https://github.com/SWE-bench/SWE-bench)
