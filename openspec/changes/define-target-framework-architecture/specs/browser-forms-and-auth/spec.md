## ADDED Requirements

### Requirement: Scaffold authentication against an external identity provider

Harpy SHALL provide scaffolding for external OIDC browser sign-in with a server-managed session and for validating bearer access tokens issued by a trusted external authority. The browser adapter SHALL use the authorization code flow with PKCE and verify callback binding and ID token claims. The bearer adapter SHALL validate issuer, intended audience, expiry, and applicable token scopes.

#### Scenario: An access token is intended for a different service

- **WHEN** the HTTP adapter receives an otherwise valid token with an unrelated audience
- **THEN** authentication fails before the operation or resource lookup begins

### Requirement: Resolve a verified principal at each application boundary

The application SHALL construct a principal with verified subject, tenant membership, and relevant grants before authorizing an operation. The application SHALL establish tenant membership and permissions from trusted identity and policy.

#### Scenario: A signed-in user requests another tenant's resource

- **WHEN** the user supplies a resource identifier or tenant selector outside their verified membership in a route parameter, input field, or header
- **THEN** the application returns the configured denied or not-found result without disclosing another tenant's data

### Requirement: Protect browser sessions and form submissions

Browser sessions SHALL use an opaque identifier in an HttpOnly cookie with production Secure and an explicit SameSite policy. Sign-in and privilege elevation SHALL rotate the session identifier. Logout and expiry SHALL revoke its use. Unsafe cookie-authenticated requests SHALL require a session-bound CSRF token and verify the configured origin policy before validation performs business reads or writes. GET and other safe request methods SHALL leave the resource unchanged.

#### Scenario: A browser submits a valid edit

- **WHEN** the session, origin, and CSRF token are valid
- **THEN** the application proceeds to authorization and operation validation

#### Scenario: An edit comes from an expired session or fails the CSRF policy

- **WHEN** the request fails the required session, token, or origin check
- **THEN** the application rejects the request without invoking the edit operation

### Requirement: Render accessible forms from a declarative model

Harpy SHALL generate editable server-rendered templates from operation field declarations and a versioned form configuration. The form configuration SHALL define field order, sections, supported controls, theme tokens, and responsive layout. It SHALL preserve the same writable field allowlist and operation bindings across layouts. Generated forms SHALL expose programmatic labels, keyboard navigation, a validation summary linked to fields, and field-level error descriptions.

#### Scenario: A developer changes the form layout or visual theme

- **WHEN** the same form is rendered with a different registered layout or theme
- **THEN** controls remain usable in narrow and wide layouts
- **AND** field names, presence semantics, and authorization rules stay consistent

#### Scenario: Validation fails after a user submits a form

- **WHEN** an authenticated and authorized submission fails operation validation
- **THEN** the form re-renders with structured field diagnostics and safely escaped non-sensitive submitted values
- **AND** passwords, raw file data, hidden authority fields, and secrets are excluded from redisplay

### Requirement: Confine form uploads to an authorized, bounded workflow

Harpy SHALL stream uploads against configured request and file count and size limits. Pending uploads SHALL be stored under generated identifiers in quarantine using verified owner and tenant scope. File acceptance SHALL enforce the configured content policy before any file becomes usable. Operations SHALL attach only authorized, validated upload references. Expired or rejected quarantined data SHALL be eligible for cleanup under the configured retention policy.

#### Scenario: An upload exceeds policy or remains uncleared in quarantine

- **WHEN** a file exceeds a configured limit, fails content checks, or remains pending
- **THEN** the resulting operation cannot attach the file
- **AND** the application does not publish it as a downloadable resource

#### Scenario: Another tenant obtains an upload reference

- **WHEN** the caller submits a valid file reference issued under another tenant or a different operation scope
- **THEN** the operation rejects the reference before updating the resource

### Requirement: Apply edits through one authorized update operation

Generated browser and JSON edit bindings SHALL delegate to the same application update operation. The operation SHALL accept only declared editable fields and SHALL authorize against the verified principal and the resolved record.

#### Scenario: The caller submits protected fields or another tenant's identifier

- **WHEN** an edit carries a field outside the declared editable set or a record outside verified tenant access
- **THEN** the update fails without changing any record

### Requirement: Detect concurrent edits atomically

The write SHALL atomically enforce resource identity, tenant scope, and the caller's expected version. A successful write SHALL advance the version. A stale version for a visible record SHALL produce a stable conflict outcome mapped to HTTP 409, with a safe browser recovery flow.

#### Scenario: Two authorized users edit the same resource version

- **WHEN** the first edit has committed and a second edit submits the previous version
- **THEN** only the first write is persisted
- **AND** the second caller receives an explicit conflict and can review current values before resubmitting
