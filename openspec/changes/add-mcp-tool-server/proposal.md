# Add an MCP Tool Server

## Why

A Harpy application can expose a business operation over HTTP, but an MCP client cannot discover and invoke that operation from a machine-readable tool definition. Harpy can reuse its HTTP pipeline while enforcing application permissions and execution limits at the tool boundary.

## What Changes

- Add an opt-in server integration for MCP Streamable HTTP and start with explicitly registered read-only tools.
- Validate tool arguments and results against schemas and resolve a trusted principal before applying per-tool and per-resource policy.
- Apply bounded request size, call rate, execution concurrency, and result size. Emit audit events without credentials or payloads.
- Provide a runnable sample using synthetic data and verify it with independent MCP clients.

## Capabilities

### New Capabilities

- `mcp-tools` defines MCP transport, tool discovery, invocation, and enforcement.

### Modified Capabilities

None.

## Impact

The integration can be packaged separately so regular Harpy HTTP apps keep their existing dependencies. The first iteration targets MCP protocol revision `2026-07-28`. Its compatibility commitment will follow the conformance and interoperability results for the selected Dart SDK.
