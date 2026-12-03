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

Validate a supplied Origin against deployment configuration and bind local examples to loopback. Authorization is optional in the MCP protocol. Harpy requires the MCP OAuth resource server profile on every remote endpoint. Publish RFC 9728 Protected Resource Metadata for the canonical MCP resource, with trusted authorization server discovery and HTTPS. Return the profile's bearer challenges for missing or invalid tokens and insufficient scopes.

The external authorization server issues tokens for this MCP resource. Accept tokens only in the Authorization header and validate the configured issuer, signature or authenticated introspection result, resource audience, validity interval, and scopes. Cache validation only within token validity and the configured revocation policy. Map caller, tenant, and permissions from verified identity and trusted application policy. Perform authorization separately for listing and for every call, URI read, or prompt retrieval. Reject token passthrough and obtain separate downstream credentials under application policy. Keep local development stdio authentication and provider credentials under their separate workspace and provider policies. [MCP authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization)

Interactive public clients use authorization code with PKCE through the external authorization server. PKCE protects the client and authorization server exchange. The Harpy resource server validates the resulting access token. Confidential machine clients are a separate opt-in profile using a supported OAuth grant or MCP authorization extension with explicit service principal mapping, narrow scopes, and conformance evidence for the selected clients and authorization server. Deployment defaults to the interactive profile. [MCP authorization security considerations](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization/security-considerations)

### Trusted registration and content

Register tools, resources, and prompts from reviewed application code or deployment configuration before accepting traffic. Use a stable identifier and a versioned, immutable registration snapshot for discovery and dispatch. Reject duplicate identifiers and inconsistent contracts at startup. A change to descriptions, schemas, templates, or handler bindings goes through deployment review and replaces the registry snapshot explicitly. Client metadata, remote content, application records, and model output are data at this boundary. Their strings cannot supply discovery descriptions, register another operation, select handler bindings, or grant permissions.

Resources resolve bounded identifiers through the registered application service and policy. Prompt entries are bounded, reviewed templates with validated arguments. Where a prompt includes application data, enforce object authorization before materializing it and keep its provenance distinct from the template. Display source and trust context to the client through supported result metadata or a documented structured result. Preserve untrusted text as data when it contains instructions or apparent tool calls. Tool output and resources enter the client as untrusted content. Schema validation and provenance help the client reason about content, and execution policy controls actual permissions.

Enable tools, resources, and prompts independently. Use the selected transport and validated request revision for capabilities, metadata, and errors. Bind discovery caching to the authorized view and registration revision. Never share a discovery response between principals with different visible entries. Check the access policy again on use after discovery.

### Validation, limits, and audit

Project JSON Schema definitions from the same reviewed operation contracts as HTTP. Resolve schema references from bundled or configured local schemas. Enforce bounds before buffering request bodies and before accepting work into the executor. Keep execution slots occupied until work actually stops, even if a deadline expires first. Pass cancellation through to cooperative service code and keep that limitation explicit. Enforce size and schema limits on encoded results. Map safe application diagnostics into revision-specific protocol errors. Record entry identifier, trace identifier, principal or configured pseudonym, policy outcome, duration, and status. Omit raw arguments, results, prompt content, resource bodies, and credentials by default.

Map approved operation milestones to the revision's progress notifications when the active request carries a progress token and its transport supports delivery. Emit bounded, monotonic progress tied to that token. Cancellation and terminal outcomes use the operation lifecycle and the revision's transport semantics. Progress text stays payload-free and grants no permissions. The development harness event stream, local MCP stdio, and runtime MCP notifications have distinct authorization and lifecycle boundaries. [MCP progress](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns/progress)

Register writes only after the approved-action service meets its contract. Resolve the current principal and resource policy at execution and route the call through that service for approval binding, idempotency, and outcome evidence.

## Sources

- [MCP 2026-07-28 Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http)
- [MCP Authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization)
- [MCP Tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools)
- [MCP Resources](https://modelcontextprotocol.io/specification/2026-07-28/server/resources)
- [MCP Prompts](https://modelcontextprotocol.io/specification/2026-07-28/server/prompts)
- [MCP Security Best Practices](https://modelcontextprotocol.io/docs/2026-07-28/tutorials/security/security_best_practices)
- [mcp_dart on pub.dev](https://pub.dev/packages/mcp_dart)
- [mcp_dart 2.4.4 transport guide](https://github.com/leehack/mcp_dart/blob/v2.4.4/doc/transports.md)
- [mcp_server on pub.dev](https://pub.dev/packages/mcp_server)
