# Webhook Integrations

## Purpose

Verify provider webhook signatures and durably record authenticated deliveries for retry-safe processing.

## Requirements

### Requirement: Verify deliveries before acceptance
The webhook integration SHALL validate the provider signature over the bounded original body before storing a delivery or invoking application logic.

#### Scenario: Signature verification fails
- **WHEN** the signature does not validate for the configured provider account
- **THEN** the delivery is rejected without starting business processing

### Requirement: Record deliveries durably and handle retries
The integration SHALL record accepted delivery identities before acknowledging receipt. Concurrent copies of the same delivery SHALL share one processing record.

#### Scenario: The provider retries a delivery
- **WHEN** the same provider account sends the same delivery identifier twice
- **THEN** both accepted attempts refer to the same processing record
- **AND** a committed local effect is not repeated

#### Scenario: Processing stops after acknowledgement
- **WHEN** the application restarts after acknowledging a delivery that has not been processed
- **THEN** the accepted delivery remains available for processing
