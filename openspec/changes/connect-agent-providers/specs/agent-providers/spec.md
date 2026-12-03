## ADDED Requirements

### Requirement: Select providers through named profiles
The CLI SHALL allow users to register and select native Codex, native Claude Code, and compatible local ACP profiles. Each profile SHALL report its supported capabilities and readiness without launching an implementation task.

#### Scenario: An installed agent already has a supported login
- **WHEN** a user selects a compatible native profile in provider-login mode
- **THEN** Harpy lets the agent use its provider login without asking for a separate API key

#### Scenario: An adapter cannot enforce a required capability
- **WHEN** a selected profile does not support a capability required by the run policy
- **THEN** the harness reports the incompatibility before the task starts

### Requirement: Reference credentials for headless authentication
Headless profiles SHALL use explicitly referenced credentials where the provider supports that mode. The harness SHALL pass the selected credential only to the provider process and exclude it from reports and verification.

#### Scenario: A headless profile is missing its credential
- **WHEN** the configured credential reference cannot be resolved
- **THEN** Harpy reports a credential configuration error without exposing the reference's value

#### Scenario: Two providers use different credentials
- **WHEN** two profiles are active during a task
- **THEN** each provider process receives only its selected provider credential
- **AND** neither credential appears in verification artifacts
