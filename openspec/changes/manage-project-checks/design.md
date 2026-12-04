# Design

## User flow and scope

Checks opens on the selected project and worktree. The wide layout has a run list and a detail pane. The narrow layout uses list and detail screens with the same selection. The run list has Local, CI, and All source filters and can show other worktrees, branches, and commits explicitly. A detached worktree uses its SHA. Selection, filters, and log position belong to the view. Run ownership belongs to recorded project, worktree, and provider identities.

The run overview shows a pipeline graph with connections for dependencies or sequential order. In the built-in Dart profile the connector shows order, and the test command still runs if the analyzer fails. The graph flows left to right when it fits and top to bottom on narrow terminals. Step colors are paired with symbols and labels. Raw output opens separately for the selected step, with recognized diagnostics highlighted. The detail pane also offers Tests, Artifacts, and Actions. Opening a failed run selects its first failed step or job in display order. Distinguish local running from CI queued, manual, cancelled, or unavailable, and show status in text. Run opens a target form for a local profile or step, a CI workflow or pipeline, or a combined action. Configure opens a local profile editor and a CI connection editor. CI definition links resolve to a known source in the workspace or the provider's revision view. Definitions with includes, generated configuration, or unresolved sources stay inspectable through available links and logs.

## Identity and storage

Use a persistent local project ID. Assign a separate identity to each registered worktree. Preserve Git SHA and branch labels as recorded observations. Store provider connection identity using provider type, origin, and provider repository ID. Scope remote run, job, and attempt IDs to that connection. A remote mapping can change without reassigning previous outcomes. Treat CI jobs from other repositories and fork pull requests as provider-reported context. Linking an isolated local result requires matching source repository and revision identity.

Persist local run, execution context, definition digest, step and attempt state, log offsets, and artifact references in application state outside the checkout. Cache bounded provider metadata and fetched evidence under the connection identity. Keep connection secrets outside both stores. A retention sweep preserves active runs, evidence required by active retries, and unresolved requests. History can still display an expired-evidence marker. Keep user-triggered downloads separate from the managed cache.

An isolated run records the commit and effective configuration read from that checkout. A live run reports observed HEAD and change state at start and finish. Even a clean live run can observe transient edits that Git checks at those two points miss. The isolated result identifies source and profile. It makes no claim that dependencies, external services, or credentials make two executions equivalent.

## Local profiles and execution

Preserve the built-in terminal commands. `/verify` starts or cancels the
fixed Dart pipeline for the current project and `/checks` opens its results.
Standalone `harpy verify [--json]` runs analysis followed by tests and
exits 0 when both pass or 1 when a check fails. JSON contains `passed` and
an ordered `checks` array whose entries contain `command`, `exitCode` and
`output`. Candidate commands verify the exact sealed Git revision. Harpy Spec
acceptance continues to resolve scenario coverage from registered, reviewed
checks independently of the configured local profile.

Proposed format is a versioned .harpy/checks.yaml with stable profile and step IDs, a project default profile, command argument lists, relative working directories, dependencies, timeout settings, referenced environment values, and report and artifact paths. Use a project script when shell behavior is needed. Preserve the existing Dart fallback for projects with a Dart manifest. Show the configuration error if the file exists and is invalid. The profile editor validates before writing, preserves unrecognized fields and comments used by hand editors where supported, detects concurrent changes, and writes atomically. An editor can open the source when a lossless form edit is unavailable.

Use a per-user local executor that starts on demand and continues independently of the terminal UI. Keep in-memory scheduling in the executor and persist state transitions before acknowledging new requests. Allow one writable local run per live worktree. Bound parallelism across independent steps and use separate checkouts for isolated runs. A profile author declares dependencies between steps that share mutable outputs. Prefer serial execution for profiles where step isolation has not been established. Isolated checkout means Git isolation. Commands retain the user's effective access to the host and services.

Use executor-owned process groups or platform equivalents. Keep a durable owner identity and process identity sufficient to distinguish a surviving group from reused identifiers after restart. On uncertainty, prevent reuse of the affected worktree until Harpy can establish process state or the user resolves it. An interrupted run remains inspectable and requires an explicit retry. Retain per-attempt output. Conservatively rebuild prerequisites unless recorded inputs and available artifacts justify reuse. A retry in a changed worktree is a new linked run.

## CI connections and commands

Start from Git remote detection and allow an explicit origin and repository mapping. Keep authentication tied to the configured origin and account. Forward credentials only to the intended API origin. Handle artifact redirects without forwarding provider credentials across origins. Use the existing workspace settings for references where they fit and an environment reference or OS credential store for secrets.

The adapter presents supported operations and their meaning. GitHub workflow retries and GitLab pipeline/job retries have different effects. The selected action must reflect the actual provider semantics. Track original and replacement attempt identities when the provider exposes them. Keep native states such as waiting for approval, manual, allowed failure, and skipped available alongside the display state. Validate the adapter matrix against GitHub.com and GitLab.com and define supported self-managed host versions during integration. Refresh active runs with rate-aware polling, pause unnecessary polling, and maintain useful cached history on failure.

Persist a request record before each remote mutation. Distinguish submitting, accepted, confirmed, rejected, and unresolved. Correlate using a returned identity or a provider-supported unique request marker. Matching a time range, ref, and actor alone is insufficient. Ambiguous responses remain unresolved and available for provider inspection. Do not replay uncertain mutations automatically. Confirm authorization and recheck the bound destination or run before applying a delayed action.

## Combined verification and dispatch

The strict combined action accepts only a provider mechanism that gives a binding guarantee for the source SHA. A ref lookup followed by a normal dispatch has a race. Both the documented GitHub workflow dispatch and GitLab create-pipeline routes take refs. Implement those as ordinary CI dispatch until a pinning mechanism is verified. A tag alone is insufficient unless the connection can establish the applicable immutability guarantee. Harpy never creates, pushes, or moves a ref for this action.

For a ref-only connection, Run can offer a separate flow that verifies an isolated commit, then opens the normal CI dispatch form on success. Show the local SHA and that the provider resolves the ref at dispatch. The user explicitly submits the remote action. If a returned run's actual SHA matches, associate it as a matching revision. If it differs, show both revisions and keep the result separate. A workflow-side SHA check may provide project-specific assurance after launch. It cannot guarantee which revision the provider selected when it created the run.

## Risk review

| Weak spot | Design decision and verification |
| --- | --- |
| Ref moves after local verification | Enable strict dispatch only with a binding guarantee. Exercise a ref move between lookup and dispatch and check that a mismatched receipt never appears as a successful association. |
| A timeout hides a successful CI action | Persist unresolved requests, reconcile by strong identity, and never replay automatically. Test concurrent matching-looking runs and a lost response after acceptance. |
| Executor crash leaves children writing | Own and reconcile process groups, record interruption, and hold the worktree when ownership is uncertain. Exercise close, crash, cancellation races, and descendants on supported platforms. |
| Shared files make parallel steps or retries unsafe | Schedule declared dependencies with bounded concurrency, separate worktrees, and rebuild unverifiable prerequisites. Check retained artifact identity and a stale or missing dependency output. |
| A live run can look like proof for a commit | Label live results consistently and tie exact associations to isolated source identity. Exercise dirty, transiently edited, detached, fork, and multiple-worktree cases. |
| Opening results can disclose credentials or write outside a destination | Sanitize terminal output, test streaming redaction across chunk boundaries, bound parsing and extraction, and check paths including symlinks and archive traversal. Redaction of known values cannot guarantee removal of secrets a command discovers or transforms. |
| Provider differences flatten meaningful states or imply unavailable actions | Keep native status, capability, and evidence details. Exercise read-only credentials, disabled workflows, protected refs, offline history, provider limits, and differing job retry behavior. |
| Interactive profiles accidentally redefine agent verification | Keep existing registered checks and verdicts independent. Verify CLI exit and JSON compatibility and run the agent harness contract tests. |

Provider API references: [GitHub workflows](https://docs.github.com/en/rest/actions/workflows), [GitHub workflow runs](https://docs.github.com/en/rest/actions/workflow-runs), [GitLab pipelines](https://docs.gitlab.com/api/pipelines/), [GitLab jobs](https://docs.gitlab.com/api/jobs/).
