## ADDED Requirements

### Requirement: Define a shared typed operation contract

Harpy SHALL support a versioned declaration of operation identifiers, input and result DTOs, field constraints, and explicit transport bindings. HTTP JSON, form submissions, and MCP tool bindings SHALL use the same operation service and field semantics. Operation and DTO declarations SHALL be independent of persistence models and SHALL describe only fields intended for the declared operation.

#### Scenario: An operation is exposed over multiple transports

- **WHEN** HTTP, a browser form, and an MCP tool invoke the same operation with equivalent input and a verified identity
- **THEN** each binding invokes the same application service and applies the same field constraints and authorization policy

#### Scenario: A caller submits an undeclared or read-only field

- **WHEN** a caller attempts to supply a field excluded from the operation input
- **THEN** the operation rejects that field before any write
- **AND** persistence-only fields remain unavailable in the published contract

### Requirement: Normalize and validate input consistently

Harpy SHALL separate transport parsing, typed field validation, and business validation. Field declarations SHALL define presence, nullability, defaults, normalization, and bounds. Transport bindings SHALL reject ambiguous representations, including duplicate values for a scalar.

#### Scenario: An invalid input violates multiple field rules

- **WHEN** a syntactically valid request violates field constraints
- **THEN** validation returns bounded issues with stable codes and field paths
- **AND** the business write does not start

### Requirement: Preserve field presence in partial updates

Partial updates SHALL preserve an omitted field. Explicit null SHALL request a clear only for nullable fields. An empty string SHALL remain a supplied value subject to the declared field rules.

#### Scenario: A form and JSON request express the same partial update

- **WHEN** two requests leave a field unchanged, clear a nullable field, or submit an empty text value using their documented encodings
- **THEN** both bind to the same typed state for presence and value
- **AND** omitted fields do not receive create-time defaults

### Requirement: Enforce business and persistence invariants

Application services SHALL enforce cross-field and state-dependent invariants. Database constraints SHALL provide the final consistency check.

#### Scenario: Concurrent requests encounter a database invariant

- **WHEN** concurrent valid inputs violate a shared persistence constraint
- **THEN** the database enforces the invariant
- **AND** the application translates the identified constraint into a stable domain outcome

### Requirement: Provide stable, transport-appropriate diagnostics

Harpy SHALL define a namespaced machine-readable diagnostic code, bounded field paths, and a correlation reference for diagnostic outcomes. HTTP JSON endpoints SHALL expose application errors as RFC 9457 Problem Details with stable problem types and applicable status codes. MCP bindings SHALL preserve the application code and safe issue details within the negotiated protocol error or tool result. CLI commands SHALL offer versioned structured diagnostics.

#### Scenario: An update is rejected through different interfaces

- **WHEN** the same invalid update is evaluated through two bindings
- **THEN** clients can recognize the same application error and field paths
- **AND** each binding presents its own transport-specific status and envelope

### Requirement: Redact public error details

Public diagnostics SHALL omit raw credentials, stack traces, database errors, and sensitive input values.

#### Scenario: An unexpected persistence failure contains sensitive details

- **WHEN** the runtime catches an unclassified failure
- **THEN** the caller receives a general error type and correlation reference without internal details

### Requirement: Export HTTP schemas and typed clients from declared contracts

Harpy SHALL produce deterministic OpenAPI 3.1 documents and typed Dart and TypeScript clients for explicitly declared HTTP JSON operations from their input and result DTOs. Standalone schema projections SHALL declare JSON Schema Draft 2020-12 and resolve references within the registered schema bundle. Projection SHALL reject unsupported constraints or encodings with a structured diagnostic.

#### Scenario: A declared operation is projected to clients

- **WHEN** a reviewed HTTP JSON contract is exported
- **THEN** OpenAPI and both client projections use the same reviewed declaration

### Requirement: Inspect HTTP coverage and compatibility

An endpoint lacking transport annotations SHALL remain callable and SHALL be reported as undocumented by contract inspection. Detection of incompatible public changes SHALL use the reviewed contract baseline.

#### Scenario: A declared HTTP operation changes its input schema

- **WHEN** a required field is added or an accepted input shape is narrowed
- **THEN** comparison reports a breaking change before publishing the updated contract

#### Scenario: A developer adds an ordinary route without an operation declaration

- **WHEN** contract generation runs against the project
- **THEN** the undocumented route is reported with a stable diagnostic
- **AND** the generator omits assumptions about its payload, access policy, and response schema
