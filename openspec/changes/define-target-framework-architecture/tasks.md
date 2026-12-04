## 1. Freeze shared contracts

- [ ] 1.1 Review operation, principal, error, queue, run and manifest contracts with acceptance fixtures.
- [ ] 1.2 Assign merge gates and owners for the active change graph and shared contract files.
- [ ] 1.3 Record initial compatibility policy, budget accounting fixtures and supported runner proof requirements.

## 2. Build shared capabilities

- [x] 2.1 Implement validation, HTTP diagnostics, OpenAPI and typed-client projections.
- [ ] 2.2 Implement run state, isolation admission, standalone verification, budgets, secret references and progress evidence.
- [x] 2.3 Implement durable jobs, inbox/outbox and adapter fault fixtures.
- [x] 2.4 Implement skill manifests, stale-copy detection and generation provenance or adoption.

## 3. Integrate and verify

- [ ] 3.1 Implement browser identity and protected edit forms with cross-tenant, stale-version and upload checks.
- [ ] 3.2 Certify provider adapters and expose missing TUI evidence and cancellation flows.
- [ ] 3.3 Validate runtime MCP with OAuth, resource and prompt policy, limits, and an independent client.
- [x] 3.4 Connect the Stripe inbox to durable work and validate upgrade and replay behavior.
- [ ] 3.5 Exercise coordinated runs, compatibility migrations and generated-code upgrades.
- [ ] 3.6 Run paired pilot evaluations and publish release regression baselines.
- [ ] 3.7 Enable write-tool registration after approval, idempotency and recovery acceptance checks pass.

## Implementation evidence

- HTTP operation, form, identity, upload and generated-client tests cover the
  shared contracts and the SQLite optimistic edit path. Identity providers and
  current membership policy remain deployment inputs.
- Queue tests cover SQLite and PostgreSQL workers. Stripe and approved-action
  transactions currently use the SQLite queue.
- Run records, event replay, workflow accounting, qualification contracts and
  read-only provider readiness are implemented. An enrolled isolation worker,
  actual provider sessions and paired release pilots still require qualification.
- Runtime MCP fixture coverage includes a separate official TypeScript client
  for discovery, tool invocation, resource reads and prompts. Complete
  release conformance and PKCE with a deployment authorization server remain
  open.
