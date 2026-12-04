# Middleware

## Purpose

Define the Shelf middleware extension point and request context behavior.

## Requirements

### Requirement: Compose application middleware
Harpy SHALL wrap the router in the middleware registered with `Harpy.use` and invoke middleware in registration order on incoming requests.

#### Scenario: Invoke middleware before routing
- **GIVEN** an application registers two middleware functions
- **WHEN** a request reaches a matching route and both functions forward it
- **THEN** the first middleware runs before the second, which runs before the route handler

### Requirement: Apply configured CORS headers
The CORS middleware SHALL answer OPTIONS directly and add the configured CORS headers to responses from downstream handlers.

#### Scenario: Handle a preflight request
- **WHEN** the CORS middleware receives OPTIONS
- **THEN** it returns HTTP 200 with CORS headers without calling the downstream handler

### Requirement: Inject a database into request context
Database middleware SHALL add the supplied database to the Shelf request context under the configured key, which defaults to `database`.

#### Scenario: Use the default context key
- **WHEN** a request passes through database middleware configured with the default key
- **THEN** the downstream Shelf request exposes the database through the `DatabaseRequest` extension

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

### Requirement: Apply middleware to a matched router scope
Router dispatch SHALL run middleware registered with `Router.use` for the matched route in registration order. Mounted routes SHALL run parent router middleware before child router middleware.

#### Scenario: Dispatch through a nested mount
- **GIVEN** application, parent router, and child router middleware are registered
- **WHEN** a request matches the mounted child route and each middleware forwards it
- **THEN** application middleware runs before parent middleware, child middleware, and the handler, in that order

#### Scenario: Dispatch to a sibling route
- **WHEN** a request matches a route outside a mounted child's scope
- **THEN** the child middleware is not invoked

#### Scenario: Return a middleware response
- **WHEN** middleware for the matched router returns a response without forwarding the request
- **THEN** that response is returned without invoking the route handler

#### Scenario: No route matches
- **WHEN** no route matches the request
- **THEN** the router returns HTTP 404 without invoking matched-route middleware
