# Add an MCP Tool Server

## Why

A Harpy application can expose a business operation over HTTP, but an MCP client cannot discover and invoke that operation from a machine-readable tool definition. Harpy can reuse its HTTP pipeline while enforcing application permissions and execution limits at the tool boundary.

## What Changes

- Add an opt-in server integration for MCP Streamable HTTP. Start with explicitly registered read-only tools, and add authorized resources and prompts as separately advertised capabilities.
- Require the MCP OAuth resource server profile for remote deployment and resolve a verified principal before applying per-entry and per-object policy.
- Project tool arguments and results from the shared Harpy operation schemas. Keep discovery metadata in a reviewed, immutable registry and treat content returned to the client as untrusted data.
- Apply bounded request size, call rate, execution concurrency, and result size. Emit audit events without credentials or payloads.
- Provide a runnable sample using synthetic data and verify it with independent MCP clients.

## Capabilities

### New Capabilities

- `mcp-tools` defines MCP transport, tool discovery, invocation, and enforcement.

### Modified Capabilities

None.

## Impact

The integration can be packaged separately so regular Harpy HTTP apps keep their existing dependencies. The first iteration targets the released MCP protocol revision `2026-07-28`. Advertise only the combinations of revision, transport, authorization mode, and capabilities proved by conformance and independent-client tests. [Official release](https://blog.modelcontextprotocol.io/posts/2026-07-28/)

## Dependencies

- Read-only runtime MCP depends on the shared schema, error, and principal contracts in [the target framework architecture](../define-target-framework-architecture/design.md) and the authorized read operation from `scaffold-agent-ready-resource`.
- Publishing write tools additionally depends on `support-approved-agent-actions`, including approval, idempotency, and outcome evidence.
