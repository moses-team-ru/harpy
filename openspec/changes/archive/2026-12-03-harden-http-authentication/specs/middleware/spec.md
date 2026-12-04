## ADDED Requirements

### Requirement: Require credential validation on protected routes
Authentication middleware SHALL admit requests to protected routes only after the corresponding credential validator approves them. Configured path exclusions SHALL bypass credential validation.

#### Scenario: Basic Auth has no validator
- **WHEN** a protected request presents Basic Auth credentials and no Basic validator is configured
- **THEN** the middleware returns HTTP 401 without invoking the downstream handler

#### Scenario: A custom Bearer validator declines
- **WHEN** a custom Bearer validator returns false
- **THEN** the middleware returns HTTP 401 without invoking the downstream handler

#### Scenario: A custom validator approves
- **WHEN** the configured validator returns true for the presented credentials
- **THEN** the middleware invokes the downstream handler with authenticated request context

#### Scenario: Built-in HS256 validation succeeds
- **GIVEN** a JWT secret is configured and no custom Bearer validator is configured
- **WHEN** the request presents a valid HS256 token
- **THEN** the middleware invokes the downstream handler with authenticated request context

#### Scenario: Request matches a configured exclusion
- **WHEN** the request matches a configured path exclusion
- **THEN** the middleware forwards the request without invoking a credential validator

#### Scenario: Credential validation fails
- **WHEN** credential parsing fails or a credential validator throws
- **THEN** the response is HTTP 401 and omits parsing and validator exception details

#### Scenario: An authenticated handler fails
- **WHEN** credentials are approved and the downstream handler throws
- **THEN** the failure propagates to the caller of the middleware

### Requirement: Redact credentials from request header logs
When request header logging is enabled, the logger SHALL redact values of `Authorization`, `Proxy-Authorization`, and `Cookie` regardless of header name casing.

#### Scenario: Log an authenticated request
- **WHEN** the logger records a request with a credential header
- **THEN** the logged header value is redacted and the downstream request retains its original value
