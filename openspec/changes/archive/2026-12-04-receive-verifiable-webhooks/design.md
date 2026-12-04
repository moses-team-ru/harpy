## Context

The useful first connector should make one real integration easy to implement and verify. The provider's documented verification and retry semantics determine the adapter contract.

## Decisions

When durable work is introduced, preserve the Stripe inbox's acceptance,
deduplication and recovery behavior. Verify the migration with the same
synthetic replay fixtures before replacing how pending deliveries are
dispatched. [Target architecture](../../define-target-framework-architecture/design.md#durable-work-and-side-effects)

Verify the exact bounded request bytes and apply the provider's replay-window rules where available. Resolve the provider account from trusted configuration. Use the provider account and delivery identifier as the uniqueness key. Acknowledge after durable receipt. Keep the receipt and processing status durable across restarts. For the first handler, commit the local database effect and its completion record in the same transaction. Test concurrent duplicates and a crash between acknowledgement and processing. Downstream remote side effects require separate idempotency or reconciliation before automatic retry. Fixtures and development replay use a separate endpoint or harness with synthetic credentials and payloads.
