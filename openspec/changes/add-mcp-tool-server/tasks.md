## 1. Transport and interoperability

- [ ] 1.1 Compare published Dart SDK releases and verify Shelf integration, supported versions, and conformance coverage.
- [ ] 1.2 Mount an opt-in MCP endpoint with explicit tool registration and protocol metadata validation.
- [ ] 1.3 Test the advertised protocol features against the official conformance suite and an independent client.

## 2. Execution boundary

- [ ] 2.1 Integrate verified principals, selective discovery and per-invocation authorization, Origin checks, and the remote OAuth resource server profile with Protected Resource Metadata and bearer challenges.
- [ ] 2.2 Project schemas from shared application contracts and enforce request and result limits, call budgets, and cooperative cancellation.
- [ ] 2.3 Test tenant isolation, invalid credentials, exhausted limits, and payload-free audit events.
- [ ] 2.4 Provide a runnable read-only application and deployment guide.

## 3. Additional capabilities

- [ ] 3.1 Test registry immutability, bounded provenance, and instruction-like content in tool results, resources, and prompts.
- [ ] 3.2 Add separately enabled resources and prompts with independent authorization and interoperability checks.
- [ ] 3.3 Map active-request progress to supported protocol notifications and verify capability and transport fallback behavior.
- [ ] 3.4 Verify any opt-in confidential machine profile against the tested grant or extension and deployment authorization server.
- [ ] 3.5 Add a mutation tool only after the approved-action contract is implemented and exercised under concurrent retries.
