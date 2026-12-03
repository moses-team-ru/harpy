## Context

MCP revision `2026-07-28` has a stateless protocol core. Streamable HTTP carries protocol version, method, and where applicable tool name in headers. The handler must verify the correspondence between request headers and the parsed message. MCP tool definitions describe callable operations and schemas. Execution permissions belong to the application.

Reuse the ticket read operation from the resource scaffold to verify runtime MCP. The local development MCP adapter is a separate change with its own workspace boundary.

## Goals / Non-Goals

- Mount MCP as an explicit Shelf integration within Harpy and reuse application services without exporting HTTP routes automatically.
- Support authenticated, bounded calls to read-only tools, with client interoperability tests.
- Keep mutation approvals, outbound MCP client connections, arbitrary execution, and older protocol revisions outside the first release.

## Decisions

### Transport and SDK

Evaluate `mcp_dart` 2.4.4 first. The tagged transport guide shows a high-level server that owns its HTTP listener and a lower-level transport that handles a `dart:io` HTTP request. Verify the seam with Shelf before selecting an integration. Check the minimum Dart SDK, dependency footprint, and whether Harpy can enforce security controls before dispatch. Compare `mcp_server` if the first integration cannot meet those requirements. Pin the evaluated version in the example and conformance environment. Run the official conformance scenarios applicable to the advertised features and verify with at least one independently maintained client. Record exact supported protocol versions.

An isolated evaluation of the published `mcp_dart` 2.4.4 package on Dart 3.13.3 confirmed discovery and invocation of a fixture tool with a strict 2026 client from the same SDK over Streamable HTTP. An invalid Origin received HTTP 403. The package declares Dart `^3.4.0`. Its IO transport accepts `HttpRequest`, so Shelf compatibility, independent client interoperability, and Harpy's authorization and limits remain integration work.

### Authorization

Validate the Origin header when present and default local examples to loopback. For remotely deployed MCP, follow the protocol's OAuth resource server authorization profile with an external authorization server and HTTPS. Validate token audience for the MCP resource. Reject token passthrough. Derive caller and tenant from verified identity, then authorize the selected tool and resource on every invocation. Apply filtering during discovery and independently during invocation.

### Validation, limits, and audit

Accept JSON Schema definitions from application code. Resolve schema references from bundled or configured local schemas. Enforce bounds before buffering request bodies and before accepting work into the executor. Keep execution slots occupied until work actually stops, even if a deadline expires first. Pass cancellation through to cooperative service code and keep that limitation explicit. Enforce a cap on the encoded result. Record tool name, trace identifier, principal or configured pseudonym, policy outcome, duration, and status. Omit raw arguments, raw results, and credentials by default.

## Sources

- [MCP 2026-07-28 Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http)
- [MCP Authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization)
- [MCP Tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools)
- [MCP Security Best Practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices)
- [mcp_dart on pub.dev](https://pub.dev/packages/mcp_dart)
- [mcp_dart 2.4.4 transport guide](https://github.com/leehack/mcp_dart/blob/v2.4.4/doc/transports.md)
- [mcp_server on pub.dev](https://pub.dev/packages/mcp_server)
