# Receive Verifiable Webhooks

## Why

Agents building an integration need realistic feedback on malformed events, retries, and duplicates. A happy-path sample leaves the behavior of a real provider untested.

## What Changes

- Add one inbound webhook integration with explicit verification and locally reproducible fixtures.
- Persist accepted delivery identities before acknowledging them and make repeat delivery safe.
- Cover signature failures, duplicate delivery, and a retry after a processing failure.

## Capabilities

### New Capabilities

- `webhook-integrations` defines acceptance, durable receipt, and retry behavior.

### Modified Capabilities

None.

## Impact

Introduces a narrow integration boundary and a test harness. The provider is selected based on the pilot workflow, with fixture replay available without live credentials.
