# Support Approved Agent Actions

## Dependencies

Approved actions depend on the shared application operation contract and
durable execution. Inbound approval and recovery tests gate write-capable
MCP tool registration. Read-only MCP can ship independently.
[Target architecture](../../define-target-framework-architecture/design.md)

## Why

Agent retries can duplicate side effects, and access to a tool does not establish consent for a specific sensitive action. Applications need a common way to authorize, approve, and audit operations that produce side effects.

## What Changes

- Separate preparation and execution for registered actions that require approval.
- Bind approval to the verified caller, tenant, action, and exact normalized input.
- Deduplicate retries and concurrent submissions with scoped idempotency keys.
- Persist decision and execution outcomes without logging credentials or full payloads.

## Capabilities

### New Capabilities

- `agent-actions` defines approved action execution and retry semantics.

### Modified Capabilities

None.

## Impact

Adds a reusable action boundary for Harpy services and future MCP write tools. Application code classifies actions and supplies the approval authority and downstream execution contract.
