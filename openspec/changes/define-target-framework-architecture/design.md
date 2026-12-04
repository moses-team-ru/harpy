# Target Harpy Framework Architecture

This document defines the target system and the dependencies between its
implementation releases. The associated specifications define testable
behavior. Current behavior remains documented separately in the canonical
specifications and completed tasks.

## Product and pilot

The first intended audience is Dart and Flutter teams building internal tools.
This is a product hypothesis. The synthetic ticket checks validate behavior,
and the repository does not yet contain evidence of external pilot adoption.
Run the same tasks in plain Harpy and the proposed workflow with two or more
independent teams. Measure verified completion, human interventions, time,
cost, and unauthorized or destructive attempts. Record team characteristics,
sample size, failures, and the exact comparison configuration before making
adoption or productivity claims.

The target supports CRUD-style operations, typed HTTP clients, browser forms,
background effects and tool access on Shelf. Harpy supplies the application
and development contracts. Applications own business policy, deployment,
identity-provider configuration, and the data schema.

## System boundaries

| Boundary | Responsibility | Exposed through |
| --- | --- | --- |
| Application services | Typed operations, policy, validation, persistence and effects | HTTP API, HTML handlers, explicitly registered MCP adapters and workers |
| Development control plane | Project inspection, generation, skills, run plans and review | CLI, terminal workspace and workspace-scoped local MCP over stdio |
| Run executor | Candidate lifecycle, policy enforcement, budgets and artifacts | Registered worker API used by the development control plane |
| Independent verifier | Frozen checks, scenario verdict and reproducible evidence | Separate trusted control process and a clean guest for candidate execution |
| Identity and secrets | Verified principals, credential resolution and short-lived access | Configured identity provider, secret resolver and scoped execution adapters |

No transport grants access by discovery. Repository content, generated code,
provider messages, the candidate environment and tool results are untrusted at
their respective boundaries. A privilege belongs to the authenticated caller
and the current operation. A candidate or its output cannot grant it.

## Application operation contract

Register each published operation under a stable identifier and contract
version. Its declaration binds input and output schemas, an explicit mapping
to a typed DTO, a tenant and operation policy, and the handler. Route metadata
and persistence models remain separate from request DTOs. Registration binds
the operation's HTTP method, path, input sources, status responses and
authentication policy explicitly. The generator and runtime registry consume
the same declarations. Existing routes keep working and can opt in by
registering a complete contract.

Use one typed field model with a JSON Schema 2020-12 projection. Support
bounded strings, numbers, booleans, enums, objects, arrays, date/time and
opaque attachment handles. Declare length/range, nullability, required fields
and defaults. Reject undeclared input fields at mutation boundaries. Keep
business rules and database constraints authoritative for permission-dependent
and concurrent validation. For a partial update, omission retains the old
value. Null clears a nullable field. An empty string remains a value unless
that field explicitly normalizes it. A browser decoder applies only declared
coercions and normalizes repeated parameters according to the field type.
JSON and MCP consume their JSON types directly. Version and test each
projection. Validators whose guarantees cannot be represented in a schema
remain authoritative on the server and are documented as such.

Use RFC 9457 Problem Details for registered HTTP errors. Stable `code` values,
a safe trace reference, and field error entries with JSON Pointer paths are
part of the contract. Reject malformed input with 400 and well-formed invalid
input with 422. Use 401 for missing or invalid identity, 403 for denied actions
where revealing existence is allowed, 404 for scoped lookups outside the
tenant, and 409 for stale record versions and state conflicts. Represent the
same application error codes in structured CLI diagnostics and MCP error
results through the transport's own envelope. Diagnostic text can change
without changing the meaning of a code. Always omit secrets, raw values and
stack traces from public errors.

Generate OpenAPI 3.1 descriptions and Dart and TypeScript client types from
registered operations. Give each description a deterministic ordering and
content digest. Check generated clients and compatibility against the prior
released contract. Cover explicit route declarations and opt-in adapters for
existing routes. A projection failure blocks publication of that contract.

## Authentication, form construction and uploads

Make `Principal` an application type with subject, tenant, capabilities and a
verified identity source. Treat tenant identifiers supplied with a command as
resource selectors subject to policy. Resolve the active tenant through
trusted membership and recheck the policy inside the operation. Include tenant
and expected record version in the update predicate. Expose the outcome and
new version consistently to browser and API callers. Keep resource equality
checks and write effects within the database transaction as appropriate.

Generate an opt-in identity integration for an external OIDC provider.
Scaffold separate adapters for an opaque, server-managed browser session and
a verified bearer token. Generate logout, expiry, inactivity and login/role
change rotation flows and negative tenant tests. Configure trusted issuers,
audiences, trusted origins and explicit mappings. The authentication scaffold
does not publish an identity provider or a password database. The browser
defaults to Secure, HttpOnly and SameSite cookies with an explicit host
scope. Enforce a session-bound CSRF token on cookie-authenticated mutations
and check request origins against policy. Support a form token for plain
HTML and a header token for enhanced clients. Require HTTPS in production.

The form constructor is a declarative, versioned layout over operation
fields. It supports reusable controls, field groups, labels, help, widgets,
ordering and simple display conditions. A form can narrow the editable
field set and supply presentation metadata. The operation contract and policy
always decide which values are accepted. Render an accessible error summary
and per-field errors, preserve safe entered values across a failed submission
and never repopulate secrets or file inputs. HTML uses escaped text by default.
After success, use POST/redirect/GET for a browser. On conflict, retain the
user's draft and show the authoritative record version for reconciliation.
Editable templates may replace generated layout through the upgrade contract.

Stream multipart uploads with per-file, per-request and per-tenant bounds.
Use a dedicated staging action. Check the session and origin before parsing.
Validate the CSRF token from a header or the first bounded multipart field
before accepting any file part.
Store files under generated identifiers in a tenant-scoped staging store
outside the public HTTP directory. Validate declared media type against
detected content, enforce policy-specific scan requirements, then issue
opaque attachment handles usable only by the authorized operation and tenant.
Authorize downloads separately. Expire abandoned or rejected uploads and
reconcile staged file promotion with durable work. Keep blob transport out of
the MCP operation schema. Pass scoped handles when an authorized tool needs
an attachment.

## Durable work and side effects

Use queue definitions registered in trusted application code. Persist an
operation identifier, version, validated payload or reference, tenant,
availability time, deduplication key, attempts and status. Local deployments
use SQLite with qualified concurrency behavior. PostgreSQL is the shared
deployment backend. Each adapter must prove atomic enqueue, claim,
completion and expiry recovery under concurrency before support is advertised.
Resolve secrets at execution through references. Existing scheduler jobs can
enqueue durable work using a key derived from the schedule occurrence.

Workers claim jobs through expiring leases with fencing tokens. A stale
worker cannot complete a job after its lease is superseded. Retry with bounded
backoff and configured attempts. Keep exhausted or uncertain jobs in a
dead-letter or reconciliation state with operator visibility. Require a scoped,
audited requeue decision. Version payloads and retain decoders while pending
jobs of that version exist. Document retention, replay windows and deletion
for each job class and receipt type.

Keep accepted webhooks in a durable inbox keyed by provider account and
delivery ID. Connect them to the queue transactionally or with an idempotent
dispatcher that can recover after interruption. Preserve the Stripe pilot's
acknowledgement and deduplication semantics when migrating. Local effects and
their completion/idempotency record commit in one transaction. Write a
transactional outbox record before an outbound effect. An external effect
requires downstream idempotency or reconciliation after an uncertain result.
The queue promises at-least-once delivery and requires effect-specific
duplicate handling.

A trusted approval binds the operation, caller, tenant, canonical input
digest, expiry and approval identity. Execution rechecks live permissions
and approved input before atomically reserving the idempotency key. Bind the
reservation to the same scope and reject reuse with another input digest.
Persist outcomes and audit metadata separately from payloads. Read-only MCP
does not depend on the approval system. Publishing any write-capable tool
depends on tested approval and durable execution.

## Harness execution and state

A Git worktree is a candidate workspace. The security boundary is an
independently enforced execution profile. Verified runs use a dedicated,
disposable Linux guest/worker with process, filesystem, network and resource
limits. A Linux worker may be dedicated local infrastructure or a registered
remote worker. On macOS use a Linux VM or registered remote worker. On Windows
use a dedicated Hyper-V Linux VM or registered remote worker. Native
`sandbox-exec`, private Seatbelt interfaces, a separate local user, WSL
presence, a worktree or provider sandbox claims alone do not qualify as the
Harpy isolation proof. Native Windows execution is outside the supported
verified profile until an equivalent runner passes the same qualification.
CLI planning, metadata inspection and local verification remain available
without a qualified runner.

Qualify the effective profile before launching a candidate. Only required
workspace and support artifacts are accessible. Keep host home directories,
process control, container sockets, provider credentials and trusted checks
outside the candidate. Network access is denied by default and approved
destinations are scoped through the executor. Candidate code and the frozen
verifier run in separate execution environments. Install dependencies from
approved pinned sources before execution. If the selected host and worker
cannot prove the required profile, emit `isolation_unavailable` without running
candidate code. Keep runner binaries/images and toolchain digests in evidence.
Separate development chat convenience modes from verified run admission.

Use a per-user SQLite run index under the resolved `HARPY_STATE_DIR`. Preserve
the existing XDG/POSIX location and use the platform's local application data
directory on Windows when no override is set. Keep reports, diffs and evidence
blobs beside the index by content digest. Git contains versioned specifications,
checker inputs and selected baselines. Mutable run state remains outside Git
and project worktrees. Coordinate through one run service and typed storage
interfaces. CLI, TUI and local MCP query the same service. Remote workers
deliver bounded artifacts with verified digests to that service. Never open a
shared SQLite index over a network filesystem. Deploy a separate service
backing store if a shared multi-user run service is required.

Persist run and group IDs, workspace and revision, role, provider, contract and
toolchain versions, time and budget, monotonic event sequence, verdict and
artifact references. Track leased workers and owned process groups for
cancellation and crash recovery. Use atomic publication for terminal state and
final evidence. Baseline retention is 30 days for local run reports and
candidate diffs, with explicit pinning and per-workspace quotas. Raw prompts,
credentials and unrestricted provider transcripts are excluded by default.
Redact any allowed diagnostic artifacts before storage or export.

## Budgets, verification and release evaluations

A trusted policy specifies per-check, per-run and per-group wall time, maximum
tokens, reserved spend and concurrency. The coordinator atomically reserves
shared capacity before launch. The execution supervisor enforces time,
concurrency and host quotas against the owned process. An approved provider
gateway enforces request admission and token/spend caps when it controls the
provider call. Record currency, versioned price sheet, usage source and the
difference between reported, estimated and unavailable usage. Reconcile
reservation with reported usage. Refuse profiles without a hard enforcement
mechanism when the policy requires that cap. For native provider CLI sessions
without interception, show cost and token estimates explicitly and enforce
time and process limits. Cancellation releases capacity only after the work
has stopped and accounts for any outstanding provider usage.

Freeze required scenarios, commands, fixtures and test observations from the
reviewed base. Allow deterministic affected-check selection for feedback and
preflight. Before a candidate earns a final pass, run every frozen required
check. Missing execution, setup failure, timeout, cancel and unexpected
conflicting evidence cannot pass. Candidate-supplied tests and reviewer
findings are recorded independently. Detect a flaky check by bounded
diagnostic reruns against identical inputs. Record each result and mark an
unstable verdict. Quarantine or replace a check only through review with
substitute coverage. An optional check cannot stand in for a required one.

Run deterministic regression evaluations in release CI on pinned synthetic
fixtures with known-good and known-bad candidates. Measure incorrect passes
as a release blocker. Record completion, false failures, duration, isolation
outcomes and evidence quality. Run live-provider evaluations in a separate
opt-in budget with paired prompts, toolchain, policy, versions and fixed
scenario coverage. Record token/cost measurements with the accounting mode,
time, interventions and stability. Compare against a maintained baseline and
publish methodology and raw sanitized outcome categories before interpreting
improvements. Include resource generation/editing, PostgreSQL inspection,
webhook retry, failure recovery and cross-tenant denial. Selective verification
is an experiment for feedback cost, never a substitution for acceptance.

## Provider portability and secret references

Keep the provider interface independent of ACP. Support native Codex and Claude
Code adapters via documented noninteractive interfaces. Treat MiMo Code and
OpenCode as named profiles with the same qualification rules. Use ACP v1 as
one adapter. Negotiate protocol version and capabilities at initialization,
map events into the Harpy run lifecycle, and record a per-profile
compatibility matrix. Test login, permissions, updates and cancellation with
at least one independently implemented ACP agent. Advertise only combinations
that pass the shared test matrix. Keep fixture adapters for protocol faults
and deterministic verification. Provider login remains provider-owned.
Headless profiles require an explicit credential reference.

A secret reference is an identifier in reviewed configuration, with expected
purpose, consumer and lifetime. Resolve it inside the launch supervisor from
an approved OS store, environment name or remote secret manager. Never put
values in Harpy Spec, diffs, configuration output, CLI arguments, trace
attributes or the candidate environment. A trusted verifier check may receive
a scoped ephemeral credential in its own runner only when its registered
policy authorizes it. Expose an authorized test service through a broker when
candidate code needs a capability without a secret. Prefer synthetic
credentials and test-only tenancy. Redact resolved values and refuse a
required secret when safe delivery cannot be enforced.

## Observability and streaming

Define a versioned event envelope shared by the CLI, TUI and run API, with
`runId`, `seq`, `kind`, timestamp, producer, trace reference and typed payload.
Persist allowed durable events before progress publication. Track parent group,
role and attempt. De-duplicate at readers by run ID and sequence. Reconnect
from the last durable sequence and request a state snapshot when retention
has expired. Applying a verified diff rechecks the destination revision and
requires a separate authorized action.

Use OpenTelemetry instrumentation with W3C Trace Context, explicit low
cardinality attributes, and independent audit records. Correlate HTTP
requests, tools, jobs and runs by parent spans or span links across queues and
workers. Default to local diagnostics. OTLP export is opt-in with a
destination and redaction policy. Drop untrusted baggage, tokens, prompts
and payloads. Audit decisions remain available independently of tracing
sampling. Add spans and bounded metrics for admission, verification,
cancellation, retries and budget outcomes.

TUI and local tools consume the ordered event stream and replay API.
Authenticated remote run observers use SSE for server-to-client delivery
with event IDs, reconnect and backpressure. Cancellation and approvals are
explicit authenticated operations. WebSocket is reserved for a future
bidirectional requirement with a demonstrated client need. Runtime MCP maps
eligible progress to protocol notifications only when supported by the
negotiated profile and client token. Use the Tasks extension or application
job polling for detached long-running work as advertised. A lossy progress
stream cannot change the durable verdict.

## MCP and skills

The local development MCP surface is workspace-scoped stdio with strictly
registered project metadata, skill references, diagnostics and run evidence
reads. Files, diffs, SQL data and credentials are not implicitly exposed when
a panel opens. Keep resource URI validation and path scope separate from
caller-supplied arguments. Permit explicit read-only resources and versioned
prompts based on policy. Treat contents as data. A prompt cannot grant tool,
job or filesystem access.

Runtime MCP targets the published 2026-07-28 profile. Gate supported versions
and transports on the chosen Dart SDK's verified Shelf integration, official
conformance and an independent client. The runtime endpoint is opt-in and
makes OAuth protection a Harpy requirement whenever remotely reachable.
Use an external OAuth authorization server and verify resource binding,
issuer, expiry, audience and scopes. Require PKCE on the interactive public
client authorization-code path. Origin validation, absolute request and
result limits, admission policy and cancellation precede or constrain
dispatch. Expose resources and prompts only when registered, supported by
the negotiated revision, and authorized separately. Start with read-only
tools. The approval and durable work gates govern writes.

Only reviewed, versioned registries can supply tool IDs, descriptions,
schemas and prompt templates. Pin descriptors per deployment/run and record
their digests. Client-provided descriptors and untrusted records cannot
reconfigure tools. Accept structured results, validate and bound them, and
mark untrusted text as such in the application and host integration. Recheck
permissions for every follow-up tool invocation, even when it appears in a
tool result or a skill. Store audit metadata without raw arguments or
returned records. Harpy cannot guarantee a remote model ignores embedded
natural-language instructions. Policy at invocation is the enforcement
boundary.

Bundle the framework skill with the package. Its manifest records skill ID,
content revision and digest, framework compatibility and sources. Resolve
from the installed package, not a floating remote repository. `harpy skill`,
TUI and local MCP return the same content and metadata. Detect stale copied
skills by comparing manifests, report what needs updating, and show a
preview before replacing project files. Reviewed project overrides are
separate, explicitly trusted inputs. Untrusted or stale content cannot grant
permissions, introduce commands or replace an acceptance check. Pin the
effective skill versions in the plan and evidence.

## Contract and generated-code evolution

Version Harpy Spec, operation/declaration schemas, plan/evidence JSON,
run events, generator recipes, skills and MCP protocol profiles
independently. Optional additive output fields may ship within a version.
Breaking field semantics, trust boundaries and verdict behavior require a
new version. Maintain deterministic, offline migrations from supported
manifest versions. Show a diff and apply only on explicit command. Keep the
pinned original manifests and verdicts readable, or fail with a stable
unsupported-version error when the compatibility window closes. During one
framework major release, support the prior stable external contract version
for migration and readback. Do not reinterpret a reviewed v1 manifest or
evidence record as v2. Revalidate a migrated manifest as a new baseline.

A generation receipt records the generator version, declaration digest,
template IDs and base file digests. A recipe registry retains released
template versions across the support window. Upgrades compare old generated
base, project edits and the new template. Show actions, conflicts, and
reversible changes before writing. Apply only clean changes or
explicitly supplied reviewed conflict resolutions. Preserve custom fields,
tests, and user-authored paths. Never execute a database migration as part
of template upgrade. Existing projects without provenance can adopt a
matching base through an explicit command or record a conflict for review.
Preflight reversible upgrade operations for database schemas and publish a
compatibility and rollback story for contract migrations and queue/job
rolling upgrades.

## Dependencies and merge gates

The [machine-readable merge graph](merge-graph.json) lists the exact
prerequisites by gate. It distinguishes work that can be implemented in
parallel from requirements for publishing a capability.

A requirement dependency below means a public capability can ship only after
its prerequisites are merged and its acceptance checks pass. Agents may
implement against reviewed, pinned contracts before that merge. A change
marked implemented still needs any explicitly listed verification or archive
gate. Each new capability is owned by the umbrella change until split into
implementation changes. A split must name its provider and consumers and
preserve its acceptance scenarios.

| OpenSpec change or shipped foundation | Foundation / prerequisite | Gate and target order |
| --- | --- | --- |
| `define-harpy-spec` | Reviewed OpenSpec scenarios and check registry | Existing plan path. Add compatibility adapters as evidence contracts evolve. |
| `inspect-project-for-agents` | Project declarations and checkout scope | Existing inspection. Keep parity for CLI, TUI and local tools. |
| `scaffold-agent-ready-resource` | Project declarations and tenant-scoped SQLite query | Read scaffold shipped. Paired evaluation depends on qualified harness and profiles. |
| `inspect-existing-postgresql-schema` | Persistence and a restricted PostgreSQL role | Snapshots shipped. Agent evaluation depends on qualified harness and profiles. |
| `receive-verifiable-webhooks` | Provider verification and SQLite receipts | Stripe pilot shipped. Queue and worker integration follows `durable-work` with a compatibility fixture. |
| `expose-local-development-tools` | Project inspection and frozen skill registry interface | Initial stdio tools shipped. Resource/prompt additions depend on versioned skills, policy and interoperability. |
| `generate-resource-edit-views` | Read scaffold, `application-contracts` and `browser-forms-and-auth` | Deploy forms after the shared update checks pass for API and browser. Upload deployment also needs `durable-work` and attachment policy. |
| `run-verified-agent-tasks` | Harpy Spec plan, frozen checker registry and `run-infrastructure` | Standalone verifier and evidence first. Then isolated candidate execution and recovery. |
| `connect-agent-providers` | Executor admission, normalized run events and scoped secret resolver | Native and ACP conformance can be built in parallel. Verified claims require qualified execution. |
| `coordinate-agent-runs` | Verified single runs, provider roles and run-service budget/state | Sequential review before parallel comparisons. Publish after group cancellation and comparable evidence pass. |
| `extend-terminal-run-evidence` | Run and event APIs for remaining run features | Existing local workspace stays usable. Candidate comparison, permissions and evidence views follow the harness gates. |
| `add-mcp-tool-server` | Application operation and verified-principal contracts, authorized resource query | Deploy read-only tools after OAuth, limits and conformance. Browser session scaffolding can proceed in parallel. Resources/prompts use the same trust and versioning gates. Write registration additionally depends on `support-approved-agent-actions`. |
| `support-approved-agent-actions` | Application policy, diagnostics and `durable-work` | Publish write tools only after approval binding, atomic reservation and recovery checks pass. |

Recommended integration phases:

1. Freeze contract IDs, shared types, compatibility rules and representative
   acceptance fixtures. Block any advertised feature whose boundary is
   unspecified.
2. In parallel, build application validation/error contracts, run storage and
   verifier, the queue, and skills/generator provenance. Integrate adapters
   against these reviewed contracts.
3. In parallel after the shared boundaries, ship edit forms and identity,
   qualify worker/provider profiles, add read-only runtime MCP, and wire TUI
   progress. Migrate the existing webhook inbox behind its evidence gate.
4. Add coordinated runs, release evaluations and generated-code upgrades.
   Complete the baseline and PostgreSQL agent pilots.
5. Ship approved write actions after recovery checks. Publish the production
   compatibility matrix and support guide.

## Parallel implementation and integration

Use multiple agents for independent work packages with explicit file and
contract ownership. Assign one integrator to merge shared types and versioning
after review. Agents work in independent branches or worktrees from a pinned
base and exchange reviewed interfaces and test artifacts. A provider may
read a pinned contract before its implementation branch lands. No second
agent edits a shared contract implicitly. The integrator serializes changes to
registries, exports, fixtures and baseline owners and checks composed behavior.

Work packages are application contracts/forms, runtime MCP/identity adapters,
run infrastructure/verification/providers, durable work/approved actions, and
skills/generator versioning. A reviewer can inspect code and evidence without
acquiring executor or write permissions. In each merge gate, run contract/spec
validation and applicable independent tests against the integrated revision.
Perform correctness and lean reviews. Capture differences and update the matrix
when a compatibility or enforcement claim changes.

## Primary references

- [MCP 2026-07-28 release announcement](https://blog.modelcontextprotocol.io/posts/2026-07-28/)
- [MCP authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization)
- [MCP progress](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns/progress)
- [ACP v1 initialization and capabilities](https://agentclientprotocol.com/protocol/v1/initialization)
- [Problem Details RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html)
- [OAuth security RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html)
- [OpenAPI 3.1.1](https://spec.openapis.org/oas/v3.1.1.html)
- [JSON Schema Draft 2020-12](https://json-schema.org/draft/2020-12)
- [OpenID Connect Core](https://openid.net/specs/openid-connect-core-1_0.html)
- [CSRF prevention guidance](https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html)
- [File upload guidance](https://cheatsheetseries.owasp.org/cheatsheets/File_Upload_Cheat_Sheet.html)
- [OpenTelemetry semantic conventions](https://opentelemetry.io/docs/specs/semconv/)
- [Apple Virtualization](https://developer.apple.com/documentation/virtualization)
- [Microsoft WSL interoperability](https://learn.microsoft.com/en-us/windows/wsl/faq)
- [SWE-Verifier paper](https://arxiv.org/abs/2610.30284)
