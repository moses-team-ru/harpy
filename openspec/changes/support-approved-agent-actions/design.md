## Context

Backend services can be called by agents repeatedly after a timeout, duplicate request, or uncertain response. Business effects may commit locally or cross into another service, which creates different failure boundaries.

Use the ticket workflow for the first approved action. Verify it through the application boundary before exposing a sensitive write operation to runtime MCP clients.

## Goals / Non-Goals

- Require trusted, scoped approval before sensitive side effects.
- Reserve idempotency keys atomically across concurrent submissions.
- Keep provider-specific approval UI and general-purpose agent orchestration outside this change.

## Decisions

The preparation operation validates the input, resolves the authorized caller and tenant, and binds a proposed action to an expiring approval from a trusted application channel. Execution rechecks current permission and exact input before it reserves an idempotency key. Scope the key to caller, tenant, and action. Reject reuse of a key for a different input. Use the same database transaction for an effect and its idempotency record where possible. For remote effects, require downstream idempotency or reconciliation of an uncertain outcome before retrying. Record the correlation identifiers and decision without recording secrets or full payloads.

## Sources
