# Framework runtime

## Application operations

Declare a typed `ApplicationOperation` once and use it with an
`HttpOperationBinding` or `mcpReadOperation`. The operation validates its input
and output, preserves omitted and explicit null values, and runs with a
`VerifiedPrincipal` resolved from trusted tenant policy. Use the HTTP registry
to generate OpenAPI and typed Dart or TypeScript clients. The runtime returns
problem details with stable codes and a correlation ID.

Browser bindings render escaped HTML from the declared form and reuse the
operation validation rules. Configure OIDC with your identity provider,
provide current membership and record access checks, and issue an opaque
browser session. Enable the SQLite versioned resource helper for conditional
writes using the record's expected version. The upload binding authorizes the
request before ingesting files. Treat staged attachment handles as temporary
and consume them under the same verified tenant.

## Queue and webhooks

Use `DurableWorkQueue` for local SQLite and `PostgreSQLDurableWorkQueue` for shared
PostgreSQL job workers. Register reviewed job definitions before workers
start. Claim an owned lease, commit local effects with completion or an
outbox record in the same database transaction, and use the persisted
idempotency key when the remote service supports it. Jobs with uncertain
non-idempotent effects require reconciliation.

The SQLite Stripe inbox can hand verified events to the queue and adopt
previous pending receipts. Approval grants bind the identity, operation
version and canonical input digest. Use `ApprovedActionExecutor` to submit
and to reauthorize at the worker before an effect. Configure a trusted
approval lookup and a live membership resolver for your deployment.

For an authenticated HTTP endpoint, resolve the principal and tenant in your
application, validate the input against the registered action contract, and
call `ApprovedActionExecutor.submit` with the verified principal, normalized
input, approval ID and idempotency key. For MCP, bind the same application
contract through `mcpApprovedAction`. Both paths return the durable job
snapshot while the authorized worker performs the effect.

After authorizing access to an individual job, inspect its audit trail with
`queue.audit(tenantId: principal.tenantId, id: job.id)`. For example, an
approved ticket closure records an `approvedSubmission` decision followed by
a `succeeded` transition. Use each entry's `at` and `transition` to show the
timeline. Audit entries can include an approval reference for authorized
reviewers.

## Runtime MCP

Mount `McpServer.middleware()` with Harpy's `use` method before middleware
that inspects request bodies. Configure the canonical HTTPS resource URL,
the issuer, the permitted Origins and OAuth scopes. Point authentication at
a trusted signature verifier or `McpIntrospection.verify`. Resolve the
tenant and application permissions from verified identity. The middleware
serves the MCP endpoint and its OAuth protected resource metadata.

Register only reviewed entries. Apply separate policies for discovery and
invocation. Use shared application operations for read tools, and explicitly
register `mcpApprovedAction` where approved durable execution is configured.
Tools, resources and prompts can be enabled independently. Server progress
uses SSE for a request carrying a progress token. Audit events omit raw
arguments and credentials.

Local `harpy mcp` uses its own stdio process and exposes local workflow
resources, prompts and skill metadata. Use `harpy skill NAME --preview` to
inspect an installed workflow and `harpy skill NAME --apply EXPECTED_COPY`
with its `expectedCopy` token to apply the displayed revision. The runtime's OAuth policy applies
to the remote endpoint.

## Run evidence and providers

```sh
harpy runs prepare harpy.task.json
harpy runs list
harpy runs show RUN_ID
harpy runs events RUN_ID --after 0
harpy providers
```

Run preparation resolves a reviewed Harpy Spec from a Git revision. Harpy Spec v2 can bind acceptance scenarios
to multiple OpenSpec changes. Use `harpy spec migrate <manifest> --to 2` to
preview the JSON Patch and `--expect` with the preview digest to apply it. It
records `isolation_unavailable` when no qualified execution worker is
connected. `RunnerQualifier` checks fresh deployment attestation before the
run store issues an attempt lease. The deployment supplies the attestor and
isolated candidate and verifier environments. Use `harpy verify` for checks
in a trusted local checkout. Provider readiness
reports distinguish installed development executables and an offline ACP
v1 protocol probe from supported verified execution.

CLI and terminal evidence are scoped to the canonical workspace root.
`RunEventsHttp` lets an application expose the ordered event feed using its
own authenticated authorization callback and a server-configured workspace.
Use `traceHttp` for payload-free W3C request traces, and opt into
`OtlpHttpTraces` to export bounded batches to a configured HTTPS collector.

## Scaffold changes

Use `harpy resource adopt <declaration.json> --recipe VERSION` to record a
matching older scaffold. Use `harpy resource upgrade <declaration.json>
--recipe VERSION` to preview changes and provide the preview digest with
`--expect` to apply them. Review any reported migration source before
running it in your deployment.

## Verification

The standard Dart tests exercise contracts, approval and queue recovery,
run evidence, and the runtime MCP transport. Run the independent client
smoke test using an isolated npm package directory.

```sh
npm install --prefix "$MCP_TEST_DIR" --ignore-scripts @modelcontextprotocol/client@2.4.0
node .github/scripts/check_runtime_mcp.mjs "$MCP_TEST_DIR"
```
