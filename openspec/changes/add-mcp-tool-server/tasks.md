## 1. Transport and interoperability

- [ ] 1.1 Compare published Dart SDK releases and verify Shelf integration, supported versions, and conformance coverage.
- [x] 1.2 Mount an opt-in MCP endpoint with explicit tool registration and protocol metadata validation.
- [ ] 1.3 Test the advertised protocol features against the official conformance suite and an independent client.

## 2. Execution boundary

- [x] 2.1 Integrate verified principals, selective discovery and per-invocation authorization, Origin checks, and the remote OAuth resource server profile with Protected Resource Metadata and bearer challenges.
- [x] 2.2 Project schemas from shared application contracts and enforce request and result limits, call budgets, and cooperative cancellation.
- [ ] 2.3 Test tenant isolation, invalid credentials, exhausted limits, and payload-free audit events.
- [x] 2.4 Provide a runnable read-only application and deployment guide.

## 3. Additional capabilities

- [ ] 3.1 Test registry immutability, bounded provenance, and instruction-like content in tool results, resources, and prompts.
- [x] 3.2 Add separately enabled resources and prompts with independent authorization and interoperability checks.
- [ ] 3.3 Map active-request progress to supported protocol notifications and verify capability and transport fallback behavior.
- [ ] 3.4 Verify any opt-in confidential machine profile against the tested grant or extension and deployment authorization server.
- [x] 3.5 Add a mutation tool only after the approved-action contract is implemented and exercised under concurrent retries.

## Current implementation

The runtime endpoint registers tools, resources and prompts, validates OAuth
access tokens and serves Protected Resource Metadata. The Dart fixtures
cover scope and tenant policy, deadlines and progress. The independent
TypeScript client smoke test exercises discovery and all three entry types.
Full official conformance, a deployment authorization-server proof and
additional registry, audit and transport fallback tests remain open.
