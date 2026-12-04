## 1. Contracts and compatibility

- [ ] 1.1 Define project, worktree, connection, revision, run, step, attempt, and request identities and state transitions.
- [ ] 1.2 Specify the versioned local profile format, execution default, validation diagnostics, source editor behavior, and migration handling.
- [x] 1.3 Record the existing terminal commands, standalone CLI and JSON behavior, and agent acceptance contract as compatibility checks.

- [ ] 1.4 Verify both hosted provider dispatch contracts and identify supported pinning mechanisms, if any. Record the ref-only fallback and the behavior for missing or ambiguous run identities.

## 2. Local executor and evidence

- [ ] 2.1 Build the durable run store and on-demand executor with atomic start records, reconnect, cancellation, timeouts, restart reconciliation, and process-tree supervision.
- [ ] 2.2 Implement live and isolated contexts, worktree ownership, bounded dependency scheduling, selected-step execution, and evidence-aware retry.
- [ ] 2.3 Add log capture and search, a JUnit XML report reader, and bounded artifact discovery, storage, safe opening, and retention.
- [ ] 2.4 Test worktree contention, dependency failure, retries with missing outputs, cancellation races, terminal closure, executor loss, and supported platform behavior.

## 3. Connected CI

- [ ] 3.1 Implement repository mapping, credential references, connection diagnostics, paginated history, and rate-aware refresh.
- [ ] 3.2 Implement GitHub Actions and GitLab CI adapters for runs, jobs, attempts, evidence, source navigation, and advertised management actions. Document supported host versions and per-provider limits.
- [ ] 3.3 Implement the durable request ledger and reconciliation for dispatch, cancellation, retry, and manual jobs.
- [ ] 3.4 Verify provider contracts with fixtures and controlled test repositories, including read-only permissions, ambiguous responses, offline or stale data, and replacement job identities.

## 4. Checks workspace

- [x] 4.1 Add the tab, status indicator, keyboard and mouse navigation, and wide and compact layouts for the built-in local checks.
- [x] 4.2 Show the built-in local checks as a pipeline graph and open highlighted output for each completed step.
- [ ] 4.3 Add source and revision filters, run details, attempt selection, live logs, test failures, artifacts, and unavailable-evidence states.
- [ ] 4.4 Add profile and CI launch flows, local profile editing and conflict handling, CI connection editing, and provider-aware action prompts.
- [x] 4.5 Route terminal /verify and /checks through Checks for the built-in local profile and cover navigation and step output in the pseudo-terminal smoke test.
- [ ] 4.6 Route verification to the configured default profile when one exists and recheck the standalone CLI and agent harness compatibility.

## 5. Local and CI coordination

- [ ] 5.1 Correlate exact results by repository and SHA, covering live runs, forks, detached worktrees, and changed mappings.
- [ ] 5.2 Implement the strict combined flow with capability gating and actual SHA verification. Implement the explicit dispatch form handoff for ref-only connections.
- [ ] 5.3 Exercise local failure, ref movement, provider mismatch, concurrent runs, and unresolved dispatch without duplicate requests.

## 6. End-to-end acceptance

- [ ] 6.1 Exercise the complete flow in the Harpy repository and a GitLab test project, including configure, local run, reconnect, CI run, failure investigation, and retry.
- [ ] 6.2 Document profile configuration, worktree scope, connection setup, supported actions, combined flow, recovery, and retention.
- [ ] 6.3 Verify the documentation against behavior and run Dart formatting, analysis, tests, the terminal smoke test, and strict OpenSpec validation before archiving.

## Current implementation

The built-in Checks view runs a fixed Dart pipeline and displays local output.
Candidate verification stores results for a reviewed commit. Configurable
profiles, a durable local executor, connected GitHub Actions and GitLab CI,
and combined execution remain open.
