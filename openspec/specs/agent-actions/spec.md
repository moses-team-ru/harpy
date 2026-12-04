# Agent Actions

## Purpose

Require current authorization and exact-input approval for sensitive actions, with durable idempotency and recovery for uncertain outcomes.

## Requirements

### Requirement: Require approval for sensitive actions
A registered sensitive action SHALL execute only after verifying current permission and approval bound to the exact action, caller, tenant, and input.

#### Scenario: The input changes after approval
- **WHEN** a caller submits different input with a previously granted approval
- **THEN** the action is denied before creating side effects

#### Scenario: The approval has expired
- **WHEN** a caller submits an action with expired approval
- **THEN** the action is denied until a new approval is obtained

### Requirement: Deduplicate repeat action submissions
Execution SHALL reserve each idempotency key atomically within the caller, tenant, and action scope. It SHALL reject reuse of the key with different input.

#### Scenario: A caller repeats a completed action
- **WHEN** the same caller submits the same action and input again with its original key and still has access
- **THEN** the executor returns the recorded outcome without repeating the effect

#### Scenario: Concurrent submissions use the same key
- **WHEN** concurrent requests submit the same approved action and key
- **THEN** at most one starts the effect and the other observes the existing operation

#### Scenario: A downstream result is uncertain
- **WHEN** a remote effect times out after it may have been applied
- **THEN** the executor tracks an uncertain outcome and retries only with downstream idempotency or after reconciling the effect
