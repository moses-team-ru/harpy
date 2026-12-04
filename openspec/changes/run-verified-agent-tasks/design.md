## Context

The ticket feature is the common example for the baseline, offline inspection, generated resources, and harness. Preserve the same acceptance statements and task budgets when comparing workflows.

## Decisions

The target run infrastructure supplies the platform support matrix, durable
run state, budget accounting, secret resolution and release evaluation
contract. This change owns the standalone verifier and candidate lifecycle
implementation against those contracts.
[Target architecture](../define-target-framework-architecture/design.md)

### Run and verify independently

Resolve a Harpy Spec manifest against the reviewed task baseline. Give the agent project inspection output and scenario descriptions assembled from that revision. Start one candidate from an explicit base. A separate filesystem workspace protects existing edits. Process isolation controls access to host files, subprocesses, and network destinations. Fail preparation if the selected platform cannot enforce its required isolation profile. Keep candidate execution and test fixtures in disposable environments.

Extract a bounded candidate diff and verify it against the known base in a clean verification environment. Keep trusted checks and fixtures outside the candidate's writable paths. Where a check runs candidate code, isolate that code from the verifier and establish success from controlled test observations. Record changed tests or spec files in the candidate report. Use the frozen acceptance check set to calculate the verdict.

A missing check, timeout, setup failure, or cancelled run cannot pass. Record stable outcomes and diagnostics, ordered events, toolchain versions, revision, artifact digests, and durations. Keep reports local by default. Omit credentials and raw prompts by default. On cancellation, stop owned child processes and release the run's resources. Preserve the candidate diff and useful diagnostics for review according to the selected retention settings.

## Weak points and verification

The ticket fixture in `test/fixtures/ticket_pilot` has a baseline and two
patches. The trusted CI script observes the candidate through loopback HTTP.
The good patch passes scoped reads and HTML escaping. The bad patch reports
a changed test file and fails independent checks. This calibrates the probes
before wiring them into the standalone Harpy Spec verifier.

| Weak point | Control | Proof |
| --- | --- | --- |
| An agent edits tests or claims success without evidence | Freeze independent acceptance checks and evaluate the diff separately | A fake agent modifies a test and prints success, but the incorrect candidate fails |
| Sandbox assumptions vary by host | Verify effective isolation before running tasks | A process cannot access unrelated local files or connection credentials in the supported profile |
| Timeouts or retries can leak processes and leave the workspace busy | Bound execution, cancel owned children, and track run resources | Timeout, interrupt, and launch failure tests leave no owned worker running |
| Different baselines make results hard to compare | Record base, check bundle, fixture, model and adapter settings, and toolchain facts | Independent runs remain attributable to exact inputs |

## Implementation sequence

1. Record the existing ticket workflow baseline and choose executable scenarios for authorized and denied reads. Retain existing regression checks.
2. Implement manifest validation and read-only plan preview in `define-harpy-spec`. Integrate project hints from `inspect-project-for-agents`.
3. Implement standalone verification with a known-good and known-bad patch, isolated fixtures, and structured evidence. Verify the check set earns its result before adding a provider.
4. Implement isolated candidate creation and cleanup. Use deterministic fake adapters to test cancellation, failures, and candidate validation.
5. Complete `connect-agent-providers` for installed CLI, ACP, and supported headless profiles.
6. Complete `coordinate-agent-runs` for sequential roles, isolated parallel candidates, review, and comparison.
7. Run the ticket workflow on the generated resource and compare verified outcomes, interventions, timing, and diff scope against the baseline. Use the same provider profile and budgets within each comparison.

The remaining Harpy roadmap covers PostgreSQL metadata, webhook integration, generated edit views, local development MCP, deployed business MCP, and approved business actions. The harness can verify work on these capabilities as they become available.

The terminal workspace is another client of harness and project inspection services. Identify runs and candidate diffs by workspace and base so the terminal view can switch projects without changing an active run's target.
